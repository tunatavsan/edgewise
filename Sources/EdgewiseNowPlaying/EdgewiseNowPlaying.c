#include "EdgewiseNowPlaying.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <Block.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// MediaRemote is private; everything is looked up at run time so a missing symbol degrades instead of failing to
// load. Option and notification names are read from the framework, with their own spelling as the fallback.
typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetIsPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*GetClientFn)(dispatch_queue_t, void (^)(CFTypeRef));
typedef CFStringRef (*ClientBundleFn)(CFTypeRef);
typedef Boolean (*SendCommandFn)(uint32_t, CFDictionaryRef);
typedef CFTypeRef (*LocalOriginFn)(void);
typedef Boolean (*SendToAppFn)(uint32_t, CFDictionaryRef, CFTypeRef, CFStringRef, uint32_t, dispatch_queue_t,
                               void (^)(uint32_t, CFArrayRef));

static RegisterFn mr_register;
static GetInfoFn mr_get_info;
static GetIsPlayingFn mr_get_is_playing;
static GetClientFn mr_get_client;
static ClientBundleFn mr_client_bundle;
static SendCommandFn mr_send_command;
static LocalOriginFn mr_local_origin;
static SendToAppFn mr_send_to_app;
static CFStringRef playing_bundle;  // the app the last report named; commands are addressed to it

static dispatch_queue_t queue;       // serial: every MediaRemote callback, fetch and write runs here
static bool fetch_scheduled;
static char *last_core;              // dedupe: the last report without its artwork bytes
static uint64_t last_artwork_hash;   // 0 when none was sent

static CFStringRef symbol_string(void *handle, const char *name) {
  CFStringRef *slot = handle ? (CFStringRef *)dlsym(handle, name) : NULL;
  if (slot && *slot) return *slot;
  return CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
}

static CFTypeRef dict_get(CFDictionaryRef dict, CFStringRef key, CFTypeID type) {
  if (!dict || !key) return NULL;
  CFTypeRef value = CFDictionaryGetValue(dict, key);
  return (value && CFGetTypeID(value) == type) ? value : NULL;
}

// --- minimal JSON writer ------------------------------------------------------------------------------------

typedef struct {
  char *bytes;
  size_t length, capacity;
} Buffer;

static void buffer_append(Buffer *b, const char *text, size_t count) {
  if (b->length + count + 1 > b->capacity) {
    b->capacity = (b->length + count + 1) * 2;
    b->bytes = realloc(b->bytes, b->capacity);
  }
  memcpy(b->bytes + b->length, text, count);
  b->length += count;
  b->bytes[b->length] = 0;
}

static void buffer_text(Buffer *b, const char *text) { buffer_append(b, text, strlen(text)); }

static void buffer_json_string(Buffer *b, const char *text) {
  buffer_text(b, "\"");
  for (const unsigned char *p = (const unsigned char *)text; *p; p++) {
    char escaped[8];
    if (*p == '"' || *p == '\\') {
      escaped[0] = '\\';
      escaped[1] = (char)*p;
      buffer_append(b, escaped, 2);
    } else if (*p < 0x20) {
      snprintf(escaped, sizeof escaped, "\\u%04x", *p);
      buffer_text(b, escaped);
    } else {
      buffer_append(b, (const char *)p, 1);
    }
  }
  buffer_text(b, "\"");
}

static void buffer_cf_string(Buffer *b, CFStringRef string) {
  char stack[512];
  if (string && CFStringGetCString(string, stack, sizeof stack, kCFStringEncodingUTF8)) {
    buffer_json_string(b, stack);
    return;
  }
  if (!string) { buffer_text(b, "\"\""); return; }
  CFIndex size = CFStringGetMaximumSizeForEncoding(CFStringGetLength(string), kCFStringEncodingUTF8) + 1;
  char *heap = malloc((size_t)size);
  if (CFStringGetCString(string, heap, size, kCFStringEncodingUTF8)) buffer_json_string(b, heap);
  else buffer_text(b, "\"\"");
  free(heap);
}

static void buffer_number(Buffer *b, double value) {
  char text[40];
  snprintf(text, sizeof text, "%.6f", value);
  buffer_text(b, text);
}

static void buffer_base64(Buffer *b, const uint8_t *bytes, size_t count) {
  static const char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  for (size_t i = 0; i < count; i += 3) {
    uint32_t chunk = (uint32_t)bytes[i] << 16;
    if (i + 1 < count) chunk |= (uint32_t)bytes[i + 1] << 8;
    if (i + 2 < count) chunk |= bytes[i + 2];
    char out[4] = {table[(chunk >> 18) & 63], table[(chunk >> 12) & 63],
                   i + 1 < count ? table[(chunk >> 6) & 63] : '=', i + 2 < count ? table[chunk & 63] : '='};
    buffer_append(b, out, 4);
  }
}

static uint64_t fnv1a(const uint8_t *bytes, size_t count) {
  uint64_t hash = 1469598103934665603ULL;
  for (size_t i = 0; i < count; i++) { hash ^= bytes[i]; hash *= 1099511628211ULL; }
  return hash ? hash : 1;
}

static void write_line(const char *text, size_t length) {
  // One write call per line: the reader never sees half a line.
  char *line = malloc(length + 1);
  memcpy(line, text, length);
  line[length] = '\n';
  size_t done = 0;
  while (done < length + 1) {
    ssize_t n = write(STDOUT_FILENO, line + done, length + 1 - done);
    if (n <= 0) { _exit(0); }  // the reader is gone
    done += (size_t)n;
  }
  free(line);
}

// --- reports --------------------------------------------------------------------------------------------------

static void emit_report(CFDictionaryRef info, CFStringRef bundle, bool is_playing) {
  Buffer b = {0};
  const uint8_t *artwork_bytes = NULL;
  size_t artwork_count = 0;
  uint64_t artwork_hash = 0;
  CFStringRef title = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoTitle"), CFStringGetTypeID());
  if (!info || CFDictionaryGetCount(info) == 0 || (!title && !bundle)) {
    buffer_text(&b, "{\"nothing\":true");
  } else {
    CFStringRef artist = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoArtist"), CFStringGetTypeID());
    CFStringRef album = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoAlbum"), CFStringGetTypeID());
    CFNumberRef duration = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoDuration"), CFNumberGetTypeID());
    CFNumberRef elapsed = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoElapsedTime"), CFNumberGetTypeID());
    CFDateRef stamp = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoTimestamp"), CFDateGetTypeID());
    CFNumberRef rate_value = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoPlaybackRate"), CFNumberGetTypeID());
    CFBooleanRef ad = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoIsAdvertisement"), CFBooleanGetTypeID());
    CFDataRef artwork = dict_get(info, CFSTR("kMRMediaRemoteNowPlayingInfoArtworkData"), CFDataGetTypeID());
    double number;

    // The info dictionary of many players has no rate; the playing state is then the rate.
    double rate = is_playing ? 1 : 0;
    if (rate_value && CFNumberGetValue(rate_value, kCFNumberDoubleType, &number)) rate = is_playing ? number : 0;

    buffer_text(&b, "{\"title\":");
    buffer_cf_string(&b, title);
    buffer_text(&b, ",\"artist\":");
    buffer_cf_string(&b, artist);
    buffer_text(&b, ",\"album\":");
    buffer_cf_string(&b, album);
    if (duration && CFNumberGetValue(duration, kCFNumberDoubleType, &number) && number > 0) {
      buffer_text(&b, ",\"duration\":");
      buffer_number(&b, number);
    }
    if (elapsed && CFNumberGetValue(elapsed, kCFNumberDoubleType, &number)) {
      buffer_text(&b, ",\"elapsed\":");
      buffer_number(&b, number);
    }
    if (stamp) {
      buffer_text(&b, ",\"timestamp\":");
      buffer_number(&b, CFDateGetAbsoluteTime(stamp) + kCFAbsoluteTimeIntervalSince1970);
    }
    buffer_text(&b, ",\"playbackRate\":");
    buffer_number(&b, rate);
    if (bundle) {
      buffer_text(&b, ",\"bundleId\":");
      buffer_cf_string(&b, bundle);
    }
    buffer_text(&b, ad && CFBooleanGetValue(ad) ? ",\"advertisement\":true" : ",\"advertisement\":false");
    if (artwork && CFDataGetLength(artwork) > 0) {
      artwork_bytes = CFDataGetBytePtr(artwork);
      artwork_count = (size_t)CFDataGetLength(artwork);
      artwork_hash = fnv1a(artwork_bytes, artwork_count);
      char id[24];
      snprintf(id, sizeof id, "%016llx", (unsigned long long)artwork_hash);
      buffer_text(&b, ",\"artworkId\":\"");
      buffer_text(&b, id);
      buffer_text(&b, "\"");
    }
  }
  // Same report as the last one (a repeated notification): nothing to say.
  if (last_core && strcmp(last_core, b.bytes) == 0) {
    free(b.bytes);
    return;
  }
  free(last_core);
  last_core = strdup(b.bytes);
  if (artwork_hash && artwork_hash != last_artwork_hash) {  // the bytes travel once per picture
    buffer_text(&b, ",\"artwork\":\"");
    buffer_base64(&b, artwork_bytes, artwork_count);
    buffer_text(&b, "\"");
  }
  last_artwork_hash = artwork_hash;
  buffer_text(&b, "}");
  write_line(b.bytes, b.length);
  free(b.bytes);
}

static void fetch_and_emit(void) {
  fetch_scheduled = false;
  mr_get_info(queue, ^(CFDictionaryRef info) {
    CFDictionaryRef kept = info ? CFRetain(info) : NULL;
    mr_get_is_playing(queue, ^(Boolean playing) {
      void (^finish)(CFStringRef) = ^(CFStringRef bundle) {
        if (playing_bundle) CFRelease(playing_bundle);
        playing_bundle = bundle ? CFRetain(bundle) : NULL;
        emit_report(kept, bundle, playing);
        if (kept) CFRelease(kept);
      };
      if (mr_get_client && mr_client_bundle) {
        mr_get_client(queue, ^(CFTypeRef client) {
          finish(client ? mr_client_bundle(client) : NULL);
        });
      } else {
        finish(NULL);
      }
    });
  });
}

// Changes arrive in bursts (info, state and app notifications for one skip): one report per tenth of a second.
static void schedule_fetch(void) {
  dispatch_async(queue, ^{
    if (fetch_scheduled) return;
    fetch_scheduled = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), queue, ^{ fetch_and_emit(); });
  });
}

static void changed(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object,
                    CFDictionaryRef userInfo) {
  schedule_fetch();
}

static void observe(CFStringRef name) {
  CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), NULL, changed, name, NULL,
                                  CFNotificationSuspensionBehaviorDeliverImmediately);
}

// --- commands -------------------------------------------------------------------------------------------------

// The command lines are flat objects of numbers; a full JSON parser would be more code than the lines it reads.
static bool number_field(const char *line, const char *key, double *out) {
  char needle[48];
  snprintf(needle, sizeof needle, "\"%s\":", key);
  const char *found = strstr(line, needle);
  if (!found) return false;
  char *end = NULL;
  double value = strtod(found + strlen(needle), &end);
  if (end == found + strlen(needle)) return false;
  *out = value;
  return true;
}

static void reply(long id, bool ok, const char *error) {
  char text[160];
  if (ok) snprintf(text, sizeof text, "{\"id\":%ld,\"ok\":true}", id);
  else snprintf(text, sizeof text, "{\"id\":%ld,\"ok\":false,\"error\":\"%s\"}", id, error);
  write_line(text, strlen(text));
}

// A seek or skip changes the position, but players announce it late (up to a second) or not at all: look at once
// and again after a while (a repeat of the same report is not written twice).
static void schedule_follow_up(void) {
  free(last_core);  // the next report is always written, even when it looks like the last one
  last_core = NULL;
  schedule_fetch();
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), queue, ^{ schedule_fetch(); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), queue, ^{ schedule_fetch(); });
}

static void handle_command(const char *line) {
  double id_value = 0, command_value = 0, number = 0;
  if (!number_field(line, "command", &command_value)) return;
  number_field(line, "id", &id_value);
  long id = (long)id_value;
  uint32_t command = (uint32_t)command_value;
  if (!mr_send_command) { reply(id, false, "MediaRemote is missing"); return; }

  CFMutableDictionaryRef options = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
  void *framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
  if (number_field(line, "position", &number)) {
    CFNumberRef value = CFNumberCreate(NULL, kCFNumberDoubleType, &number);
    CFDictionarySetValue(options, symbol_string(framework, "kMRMediaRemoteOptionPlaybackPosition"), value);
    CFRelease(value);
  }
  if (number_field(line, "interval", &number)) {
    CFNumberRef value = CFNumberCreate(NULL, kCFNumberDoubleType, &number);
    CFDictionarySetValue(options, symbol_string(framework, "kMRMediaRemoteOptionSkipInterval"), value);
    CFRelease(value);
  }
  // Addressed to the playing app with an answer when possible: the plain call only says that MediaRemote took the
  // command, while some players (Spotify) turn a seek away now and then. A seek is therefore tried once more.
  CFStringRef target = playing_bundle ? CFRetain(playing_bundle) : NULL;
  if (mr_send_to_app && target) {
    CFDictionaryRef kept = CFRetain(options);
    CFTypeRef origin = mr_local_origin ? mr_local_origin() : NULL;
    __block void (^attempt)(int) = NULL;
    attempt = Block_copy(^(int tries_left) {
      mr_send_to_app(command, kept, origin, target, 0, queue, ^(uint32_t error, CFArrayRef results) {
        if (error != 0 && tries_left > 0 && command == 24) {
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), queue, ^{ attempt(tries_left - 1); });
          return;
        }
        reply(id, error == 0, "the player turned the command away");
        CFRelease(kept);
        CFRelease(target);
        Block_release(attempt);
        schedule_follow_up();
      });
    });
    attempt(1);
    CFRelease(options);
    return;
  }
  if (target) CFRelease(target);
  bool accepted = mr_send_command(command, options) != 0;
  CFRelease(options);
  reply(id, accepted, "MediaRemote refused the command");
  schedule_follow_up();
}

static void *read_commands(void *unused) {
  char *line = NULL;
  size_t capacity = 0;
  while (getline(&line, &capacity, stdin) > 0) {
    char *copy = strdup(line);
    dispatch_async(queue, ^{ handle_command(copy); free(copy); });
  }
  _exit(0);  // stdin closed: the app is gone (or stopped us)
  return NULL;
}

void edgewise_now_playing_run(void) {
  void *framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
  if (!framework) { fprintf(stderr, "MediaRemote could not be loaded\n"); return; }
  mr_register = (RegisterFn)dlsym(framework, "MRMediaRemoteRegisterForNowPlayingNotifications");
  mr_get_info = (GetInfoFn)dlsym(framework, "MRMediaRemoteGetNowPlayingInfo");
  mr_get_is_playing = (GetIsPlayingFn)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
  mr_get_client = (GetClientFn)dlsym(framework, "MRMediaRemoteGetNowPlayingClient");
  mr_client_bundle = (ClientBundleFn)dlsym(framework, "MRNowPlayingClientGetBundleIdentifier");
  mr_send_command = (SendCommandFn)dlsym(framework, "MRMediaRemoteSendCommand");
  mr_local_origin = (LocalOriginFn)dlsym(framework, "MRMediaRemoteGetLocalOrigin");
  mr_send_to_app = (SendToAppFn)dlsym(framework, "MRMediaRemoteSendCommandToApp");
  if (!mr_register || !mr_get_info || !mr_get_is_playing) { fprintf(stderr, "MediaRemote lacks a symbol\n"); return; }

  setvbuf(stdout, NULL, _IONBF, 0);
  queue = dispatch_queue_create("edgewise.now-playing", DISPATCH_QUEUE_SERIAL);
  mr_register(queue);
  observe(symbol_string(framework, "kMRMediaRemoteNowPlayingInfoDidChangeNotification"));
  observe(symbol_string(framework, "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"));
  observe(symbol_string(framework, "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"));
  observe(symbol_string(framework, "kMRMediaRemoteNowPlayingPlaybackStateDidChangeNotification"));

  pthread_t reader;
  pthread_create(&reader, NULL, read_commands, NULL);
  schedule_fetch();  // the first report, before any change
  CFRunLoopRun();    // notifications are delivered through this thread's run loop
}
