import QtQuick
import Quickshell
import Quickshell.Io

// The working half of the Layer Lens drop-down: what Bazecor is doing, what its
// settings are, and the things that can be asked of it. It draws nothing. LensPanel.qml owns one, and LensControls.qml shows what it holds.
//
// Everything that leaves here for another program goes as an argv with no
// shell in between. See the notes on each Process below.
Item {
    id: root
    visible: false

    // This plugin's entry in shell.json, as the bar hands it to the widget.
    property var settings: ({})

    // True while the drop-down is open, the only time the state here is on
    // show and worth keeping fresh.
    property bool watching: false

    // The overlay may have been shown or hidden: worth asking the compositor.
    signal overlayMayChange()
    // An action that leaves the drop-down with nothing more to do.
    signal closeRequested()

    function setting(name, fallback) {
        var value = settings ? settings[name] : undefined
        return value === undefined || value === null ? fallback : value
    }

    // bazecorCommand comes from shell.json, which is editable, so it is treated
    // as untrusted. It names one executable — a bare name looked up on PATH, or
    // an absolute path — and nothing else. Anything outside that shape is
    // refused rather than sanitised, and it is never handed to a shell: see
    // resolveProc, flagProc and launchBazecor, which pass it as an argv element.
    readonly property int maximumCommandCharacters: 4096
    readonly property string configuredCommand: {
        var value = setting("bazecorCommand", "bazecor")
        if (typeof value !== "string" || value.length > maximumCommandCharacters)
            return ""
        return value
    }

    readonly property bool commandWellFormed:
        root.configuredCommand.length > 0
        && /^(?:[A-Za-z0-9._][A-Za-z0-9._+-]*|\/[A-Za-z0-9._+\/-]+)$/.test(root.configuredCommand)

    readonly property string commandForDisplay: {
        if (!root.configuredCommand)
            return "the configured Bazecor command"
        return root.configuredCommand.slice(0, 160).replace(
            /[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g,
            "�"
        )
    }

    // Absolute path of the executable once resolved, or "" if it could not be.
    // Only ever set from resolveProc's output, never from the setting directly.
    property string resolvedPath: ""

    // Whether the overlay is on screen. Set by LensPanel, which is the one
    // that can ask the compositor.
    property bool overlayVisible: false

    // Whether bazecorCommand actually resolves. Without this a missing Bazecor
    // just gives you a button that does nothing: bar.run() hands the command to
    // a shell, the shell can't find it, and nothing comes back. The window rules
    // are unaffected either way — they never touch Bazecor.
    property bool bazecorFound: true

    // The helper takes the name as an argv element, so no shell parses it, and
    // guarantees at most 4097 output bytes before StdioCollector sees them.
    Process {
        id: resolveProc
        stdout: StdioCollector {
            onStreamFinished: {
                // Recheck the helper's output contract before normalization in
                // this long-lived process.
                if (text.length > root.maximumCommandCharacters + 1) {
                    root.resolvedPath = ""
                    root.bazecorFound = false
                    return
                }
                var line = text.trim().split("\n")[0] || ""
                root.resolvedPath = line.indexOf("/") === 0 ? line : ""
                root.bazecorFound = root.resolvedPath.length > 0
            }
        }
    }

    function checkBazecor() {
        if (!root.commandWellFormed) {
            root.resolvedPath = ""
            root.bazecorFound = false
            return
        }
        resolveProc.command = [root.resolveCommandScript, root.configuredCommand]
        resolveProc.running = true
    }

    // Relaunching Bazecor with a flag reaches the running instance through its
    // single-instance lock. It is the only way in: a global shortcut registered
    // by the app never fires under Wayland. --toggle-lens shows and hides the
    // overlay, and the --lens-* flags and --quit are the rest of its tray menu.
    // --tray-icon takes the icon that menu hangs from away, and brings it back.
    //
    // Deliberately not bar.run(), which hands a string to `bash -lc`. This runs
    // the resolved absolute path as argv[0] with one flag as argv[1], so no
    // shell sees the value from shell.json at any point. Each flag is a fixed
    // name with a word or a number this file chose, and its shape is checked
    // once more before it is used.
    //
    // They go one at a time. Each is a whole Bazecor launch that hands its flag
    // over and exits, a fifth of a second or so, and a slider can ask for
    // several in that time.
    property var pendingFlags: []

    Process {
        id: flagProc
        onExited: {
            flagWatchdog.stop()
            Qt.callLater(root.sendNextFlag)
        }
    }

    // A launch that has not handed over and gone within a few seconds is not
    // going to, and nothing queued behind it should wait on it for ever.
    Timer {
        id: flagWatchdog
        interval: 5000
        onTriggered: flagProc.running = false
    }

    function sendFlag(flag) {
        if (!root.resolvedPath || !root.bazecorRunning)
            return
        if (!/^--[a-z]+(?:-[a-z]+)*(?:=(?:on|off|[0-9]{1,3}))?$/.test(flag))
            return
        // Only what the running build is seen to take. See flagSupport.
        if (flag === "--toggle-lens" ? !root.canToggle : !root.canSet)
            return
        // A newer value for a setting replaces an older one still waiting.
        // Toggles are kept: two of them are two presses.
        var name = flag.split("=")[0]
        var queue = []
        for (var i = 0; i < pendingFlags.length; i++)
            if (name === "--toggle-lens" || pendingFlags[i].split("=")[0] !== name)
                queue.push(pendingFlags[i])
        queue.push(flag)
        pendingFlags = queue
        sendNextFlag()
    }

    function sendNextFlag() {
        if (flagProc.running || pendingFlags.length === 0 || !root.resolvedPath)
            return
        var queue = pendingFlags.slice()
        var flag = queue.shift()
        pendingFlags = queue
        flagProc.command = [root.resolvedPath, flag]
        flagProc.running = true
        flagWatchdog.restart()
    }

    // Whether there is a Bazecor to send a flag to. Sending one when there is
    // not would start Bazecor with it instead, and a Bazecor without these
    // flags would answer by opening its main window. The helper reads the lock
    // Bazecor holds while it runs; see bazecor-status.py.
    property bool bazecorRunning: false

    // What to do once the answer is in, for the one action that can be asked
    // for while the last answer is stale: a right click on the bar icon.
    property string afterStatus: ""

    Process {
        id: statusProc
        stdout: StdioCollector {
            onStreamFinished: {
                var was = root.bazecorRunning
                root.bazecorRunning = text.length <= 16 && text.trim() === "running"
                // A Bazecor that was not there a moment ago may be another
                // build than the last one looked at.
                if (root.bazecorRunning && !was)
                    root.checkFlags()
                var next = root.afterStatus
                root.afterStatus = ""
                if (next === "toggle")
                    root.toggleNow()
            }
        }
    }

    function checkRunning() {
        if (statusProc.running)
            return
        statusProc.command = [root.statusScript]
        statusProc.running = true
    }

    // Only while the drop-down is open, which is the only time its answer is
    // on show. Bazecor can be started and stopped from elsewhere.
    Timer {
        interval: 2000
        repeat: true
        running: root.watching
        onTriggered: root.checkRunning()
    }

    // Starting and quitting take a moment to show up in the lock.
    Timer {
        id: statusBurst
        property int remaining: 0
        interval: 500
        repeat: true
        onTriggered: {
            root.checkRunning()
            remaining -= 1
            if (remaining <= 0)
                stop()
        }
    }

    function watchForChange() {
        statusBurst.remaining = 12
        statusBurst.restart()
    }

    function toggleLens() {
        if (!root.resolvedPath)
            return
        root.afterStatus = "toggle"
        root.checkRunning()
    }

    function toggleNow() {
        if (!root.bazecorRunning) {
            root.startBazecor()
            return
        }
        root.sendFlag("--toggle-lens")
        root.overlayMayChange()
    }

    // Detached, so a Bazecor started from here outlives a shell restart, and
    // run as an argv with no shell, like the flags above.
    function launchBazecor(args) {
        if (!root.resolvedPath)
            return
        Quickshell.execDetached([root.resolvedPath].concat(args))
        root.watchForChange()
    }

    // --hidden is how Bazecor's own login entry starts it: in the tray, with no
    // window, when it is set to keep running in the background.
    function startBazecor() { root.launchBazecor(["--hidden"]) }

    // A launch with no flag brings the running Bazecor's window up, or starts
    // Bazecor if there is none.
    function openBazecor() {
        root.launchBazecor([])
        root.closeRequested()
    }

    function quitBazecor() {
        root.sendFlag("--quit")
        root.watchForChange()
    }

    // Which of the flags above the running Bazecor takes: "all", "toggle" for
    // --toggle-lens and no more, "none", or "unknown" when that could not be
    // told. A build from before a flag existed takes it for an ordinary second
    // launch and brings up its main window, so a flag it lacks is never sent
    // to it and the drop-down leaves out what would send one. On "unknown"
    // everything is offered. See bazecor-flags.py for how it is told.
    //
    // It is asked when a running Bazecor is first seen and each time the
    // drop-down opens, and the last answer is kept while Bazecor is stopped:
    // nothing is sent then anyway, and the next start asks again.
    property string flagSupport: "unknown"
    readonly property bool canToggle: flagSupport !== "none"
    readonly property bool canSet: flagSupport === "all" || flagSupport === "unknown"

    // The helper takes no arguments and answers with one word.
    Process {
        id: flagsProc
        stdout: StdioCollector {
            onStreamFinished: {
                var word = text.length <= 16 ? text.trim() : ""
                root.flagSupport =
                    ["all", "toggle", "none"].indexOf(word) !== -1 ? word : "unknown"
            }
        }
    }

    function checkFlags() {
        if (flagsProc.running)
            return
        flagsProc.command = [root.flagsScript]
        flagsProc.running = true
    }

    // Bazecor's settings, read from the file it keeps them in. That file is
    // only ever read here: changes go through the flags above, so Bazecor
    // applies and saves them itself. Watching the file means a change made in
    // Bazecor's Preferences or its tray menu shows up here as well.
    readonly property string bazecorConfigPath:
        (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
        + "/Bazecor/config.json"
    readonly property int maximumConfigCharacters: 4 * 1024 * 1024

    // The file's "lens" object, Layer Lens's settings: {} if the file has none
    // yet, null if the file could not be read.
    property var lensConfig: null
    // Its "settings" object, the ones for Bazecor as a whole, on the same terms.
    property var appConfig: null

    function section(parsed, name) {
        var found = parsed[name]
        return found && typeof found === "object" && !Array.isArray(found) ? found : ({})
    }

    function readBazecorConfig(raw) {
        var lens = null
        var app = null
        if (typeof raw === "string" && raw.length <= maximumConfigCharacters) {
            try {
                var parsed = JSON.parse(raw)
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    lens = section(parsed, "lens")
                    app = section(parsed, "settings")
                }
            } catch (e) {
                lens = null
                app = null
            }
        }
        lensConfig = lens
        appConfig = app
        // What the file now agrees with no longer needs holding.
        var kept = ({})
        for (var name in held)
            if (stored(name) !== held[name])
                kept[name] = held[name]
        held = kept
    }

    // The names Bazecor keeps under "settings". Every other one read here is
    // Layer Lens's.
    readonly property var appNames: ["runInBackground", "trayIcon"]

    // What the file has for a name, undefined if it has nothing.
    function stored(name) {
        var from = appNames.indexOf(name) !== -1 ? appConfig : lensConfig
        return from ? from[name] : undefined
    }

    FileView {
        path: root.bazecorConfigPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.readBazecorConfig(text())
        onLoadFailed: {
            root.lensConfig = null
            root.appConfig = null
        }
    }

    // A value just asked for, shown until the file catches up, so a switch
    // moves when it is clicked and not a moment later. Dropped after a few
    // seconds if the file never agrees: then Bazecor did not take it.
    property var held: ({})

    Timer {
        id: heldTimeout
        interval: 3000
        onTriggered: root.held = ({})
    }

    function hold(name, value) {
        var next = ({})
        for (var key in held)
            next[key] = held[key]
        next[name] = value
        held = next
        heldTimeout.restart()
    }

    // The fallbacks are Bazecor's own defaults. Anything of the wrong type is
    // treated as missing, as Bazecor does.
    function lensValue(name, fallback) {
        var value = held[name]
        if (value === undefined)
            value = stored(name)
        if (typeof value !== typeof fallback)
            return fallback
        return typeof value === "number" && !isFinite(value) ? fallback : value
    }

    readonly property bool settingsKnown: lensConfig !== null
    readonly property bool lensEnabled: lensValue("enabled", false)
    readonly property bool resizeMode: lensValue("resizeMode", false)
    readonly property bool autoShow: lensValue("overlayAutoShow", true)
    readonly property int displaySeconds:
        Math.max(1, Math.min(10, Math.round(lensValue("overlayAutoShowDuration", 3000) / 1000)))
    readonly property int opacityPercent:
        Math.max(10, Math.min(100, Math.round(lensValue("opacity", 0.85) * 100)))

    // Bazecor has a tray icon only while it is set to keep running in the
    // background, and then unless the icon was turned off.
    readonly property bool runInBackground: lensValue("runInBackground", false)
    readonly property bool trayIcon: lensValue("trayIcon", true)

    function setTrayIcon(on) {
        var value = on === true
        root.hold("trayIcon", value)
        root.sendFlag("--tray-icon=" + (value ? "on" : "off"))
    }

    function setResizeMode(on) {
        var value = on === true
        root.hold("resizeMode", value)
        root.sendFlag("--lens-resize-mode=" + (value ? "on" : "off"))
        // Turning it on brings a hidden overlay up.
        root.overlayMayChange()
    }

    function setAutoShow(on) {
        var value = on === true
        root.hold("overlayAutoShow", value)
        root.sendFlag("--lens-auto-show=" + (value ? "on" : "off"))
    }

    function setDisplaySeconds(seconds) {
        var value = Math.round(Number(seconds))
        if (!isFinite(value))
            return
        value = Math.max(1, Math.min(10, value))
        root.hold("overlayAutoShowDuration", value * 1000)
        root.sendFlag("--lens-display-time=" + value)
    }

    function setOpacityPercent(percent) {
        var value = Math.round(Number(percent))
        if (!isFinite(value))
            return
        value = Math.max(10, Math.min(100, value))
        root.hold("opacity", value / 100)
        root.sendFlag("--lens-opacity=" + value)
    }

    // Settings live in this plugin's own shell.json entry. The write is done by
    // set-flag.py next to this file, invoked with the key and value as argv
    // rather than as shell text, so nothing here can be turned into a command.
    // The script opens shell.json once with O_NOFOLLOW and does everything from
    // that descriptor, then writes through a securely created temp file in the
    // same directory and renames it into place.
    Process { id: setFlagProc }

    readonly property string setFlagScript:
        String(Qt.resolvedUrl("set-flag.py")).replace(/^file:\/\//, "")
    readonly property string resolveCommandScript:
        String(Qt.resolvedUrl("resolve-command.py")).replace(/^file:\/\//, "")
    readonly property string statusScript:
        String(Qt.resolvedUrl("bazecor-status.py")).replace(/^file:\/\//, "")
    readonly property string flagsScript:
        String(Qt.resolvedUrl("bazecor-flags.py")).replace(/^file:\/\//, "")

    function setFlag(key, value) {
        setFlagProc.command = [root.setFlagScript, key, value ? "true" : "false"]
        setFlagProc.running = true
    }

    Component.onCompleted: { checkBazecor(); checkRunning() }

    onWatchingChanged: {
        if (!watching)
            return
        checkBazecor()
        checkRunning()
        if (bazecorRunning)
            checkFlags()
    }
}
