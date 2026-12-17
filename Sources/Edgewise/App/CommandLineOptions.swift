/// The command-line tools, for `--help` and for turning down an option Edgewise does not know.
enum CommandLineOptions {
    static let usage = """
        usage: Edgewise [option]
          (no option)               start Edgewise and open its window
          --release                 free the pointer if anything left it frozen, then exit
          --devices                 list trackpads, the private symbols that resolve, and the actuator
          --levels                  read volume, brightness and the boost headroom (changes nothing)
          --now-playing[=seconds]   watch what the system reports as playing
          --window                  show the window placement would act on, every slot of the strip, where each
                                    would put it and the margin in use (moves nothing)
          --outputs                 list the sound outputs and what kind each is (changes nothing)
          --diagnose                health and a settings summary
          --selftest [--seconds=N]  run the gesture engine on live touches without acting, then report
          --snapshot-ui=<folder>    render the window's screens to PNG files, off screen
          --snapshot-hud=<folder>   render every HUD state and motion filmstrip to PNG files, off screen
          --preview-hud             play the HUD preview on screen and print each motion's frame timing (changes nothing)
          --calibration-feed=<frames.jsonl>  run a recorded session through calibration, off screen
        """

    /// Options that take no value, and those written `--name=value` (or bare, where the value is optional).
    private static let plain: Set<String> = ["--release", "--devices", "--levels", "--window", "--outputs", "--diagnose", "--selftest",
        "--preview-hud", "--now-playing", "--kill-helper", "--seek-here"]
    private static let valued: Set<String> = ["--now-playing", "--seconds", "--snapshot-ui", "--snapshot-hud",
        "--calibration-feed"]

    /// nil when the arguments are fine; the usage for `--help`; an error line plus the usage for an unknown option.
    /// Single-dash arguments are left alone: macOS and Xcode pass their own (`-NSDocumentRevisionsDebugMode`, `-psn_`).
    static func check(_ arguments: ArraySlice<String>) -> String? {
        for argument in arguments where argument.hasPrefix("--") || argument == "-h" {
            if argument == "--help" || argument == "-h" { return usage }
            let name = argument.split(separator: "=", maxSplits: 1).first.map(String.init) ?? argument
            let known = argument.contains("=") ? valued.contains(name) : plain.contains(name)
            if !known { return "Edgewise: unknown option \(argument)\n\n" + usage }
        }
        return nil
    }
}
