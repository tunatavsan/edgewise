#ifndef EDGEWISE_NOW_PLAYING_H
#define EDGEWISE_NOW_PLAYING_H

/// Runs the now-playing reader until stdin closes: writes one JSON object per line to stdout whenever what plays
/// changes, and reads commands from stdin. Called by /usr/bin/perl through DynaLoader.
void edgewise_now_playing_run(void);

#endif
