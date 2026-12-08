import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

// Bar icon plus its drop-down for Bazecor's Layer Lens.
//
// Layer Lens draws your current keyboard layer on screen. On Wayland an
// application cannot float, pin, or place its own window, so everything that
// makes that overlay behave like an overlay comes from the compositor — which
// is what this plugin supplies, and what these switches control.
Panel {
    id: root
    moduleName: "io.github.jondkinney.bazecor-lens"
    ipcTarget: "io.github.jondkinney.bazecor-lens"

    readonly property string pluginId: "io.github.jondkinney.bazecor-lens"
    readonly property string overlayTitle: "Dygma Lens"

    function setting(name, fallback) {
        var value = settings ? settings[name] : undefined
        return value === undefined || value === null ? fallback : value
    }

    // bazecorCommand comes from shell.json, which is editable, so it is treated
    // as untrusted. It names one executable — a bare name looked up on PATH, or
    // an absolute path — and nothing else. Anything outside that shape is
    // refused rather than sanitised, and it is never handed to a shell: see
    // resolveProc and toggleProc, which pass it as an argv element.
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

    readonly property color foreground: bar ? bar.foreground : Color.foreground
    readonly property color dim: Qt.darker(foreground, 1.55)
    readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

    // The bar sizes each widget slot from its item's implicit size, and Panel
    // is a bare Item whose implicit size stays 0 -- without this the icon
    // renders into a zero-width slot at shell start and never appears.
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    function refreshVisible() {
        Hyprland.refreshToplevels()
        var model = Hyprland.toplevels
        var list = model && model.values ? model.values : []
        for (var i = 0; i < list.length; i++)
            if (list[i] && list[i].title === root.overlayTitle) {
                root.overlayVisible = true
                return
            }
        root.overlayVisible = false
    }

    // Relaunching Bazecor with the flag reaches the running instance through its
    // single-instance lock. It is the only way in: a global shortcut registered
    // by the app never fires under Wayland.
    //
    // Deliberately not bar.run(), which hands a string to `bash -lc`. This runs
    // the resolved absolute path as argv[0] with the flag as argv[1], so no
    // shell sees the value from shell.json at any point.
    Process { id: toggleProc }

    function toggleLens() {
        if (!root.resolvedPath)
            return
        toggleProc.command = [root.resolvedPath, "--toggle-lens"]
        toggleProc.running = true
        settleToggle.restart()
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

    function setFlag(key, value) {
        setFlagProc.command = [root.setFlagScript, key, value ? "true" : "false"]
        setFlagProc.running = true
    }

    Component.onCompleted: { refreshVisible(); checkBazecor() }

    onOpenedChanged: if (opened) { refreshVisible(); checkBazecor() }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event && (event.name === "openwindow" || event.name === "closewindow"))
                root.refreshVisible()
        }
    }

    // The window takes a moment to map or unmap after a toggle lands.
    Timer {
        id: settleToggle
        interval: 900
        onTriggered: root.refreshVisible()
    }

    BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        // Use the button's own text slot rather than a custom iconComponent: it
        // renders the glyph in the bar's icon font, which a hand-rolled Text has
        // no way to know about — it just draws tofu.
        text: "󰌌"
        // Dimmed while the overlay is off screen, the same way the rest of the
        // bar shows an inactive module.
        foreground: root.overlayVisible ? root.barForeground : Qt.darker(root.barForeground, 1.55)
        tooltipText: (root.overlayVisible ? "Layer Lens is showing" : "Layer Lens is hidden")
            + "\nLeft click for settings · right click to toggle"
        onPressed: function (buttonCode) {
            if (buttonCode === Qt.RightButton)
                root.toggleLens()
            else
                root.toggle()
        }
    }

    KeyboardPanel {
        id: panel
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        contentWidth: panel.fittedContentWidth(Style.space(360))
        // Seven switches with a wrapped hint each come to more than the 520
        // this used to stop at, and nothing here scrolls: a lower cap would
        // just cut the last switch off. The screen still bounds it.
        contentHeight: panel.fittedContentHeight(content.implicitHeight, Style.space(760))

        ColumnLayout {
            id: content
            width: parent.width
            spacing: Style.space(4)

            PanelSectionHeader {
                Layout.fillWidth: true
                text: "Layer Lens"
                fontFamily: root.fontFamily
                foreground: root.foreground
            }

            // Show/hide, the thing most likely to be wanted on opening this.
            Button {
                visible: root.bazecorFound
                Layout.fillWidth: true
                text: root.overlayVisible ? "Hide the overlay" : "Show the overlay"
                iconText: root.overlayVisible ? "󰛐" : "󰛑"
                fontFamily: root.fontFamily
                foreground: root.foreground
                onClicked: root.toggleLens()
            }

            // Showing and hiding needs Bazecor; the rules below do not. Say so
            // rather than leaving a button that quietly does nothing.
            ColumnLayout {
                visible: !root.bazecorFound
                Layout.fillWidth: true
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    text: "Can't find " + root.commandForDisplay
                    textFormat: Text.PlainText
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    maximumLineCount: 1
                    wrapMode: Text.NoWrap
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: "Showing and hiding needs Bazecor on your PATH, or bazecorCommand set to it. The settings below work regardless."
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.WordWrap
                }
            }

            PanelSeparator { Layout.fillWidth: true }

            Repeater {
                model: [
                    {
                        key: "floatOverlay",
                        label: "Keep it floating",
                        hint: "Stops the overlay being tiled into your layout"
                    },
                    {
                        key: "pinOverlay",
                        label: "Follow me across workspaces",
                        hint: "An overlay you can only see on one workspace is not much of an overlay"
                    },
                    {
                        key: "themedBorder",
                        label: "Border in your theme colour",
                        hint: "Themed while focused, invisible when not"
                    },
                    {
                        key: "rememberPosition",
                        label: "Reopen where you left it",
                        hint: "Wayland lets no app place its own window, so the compositor is told"
                    },
                    {
                        key: "noInitialFocus",
                        label: "Leave keyboard focus alone",
                        hint: "Otherwise the overlay takes your typing each time it appears"
                    },
                    {
                        key: "noTitlebar",
                        label: "No title bar",
                        hint: "Leaves off the bar Omarchy puts on floating windows"
                    },
                    {
                        key: "noBlur",
                        label: "No blur behind it",
                        hint: "Keeps what is under the overlay sharp"
                    }
                ]

                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            Layout.fillWidth: true
                            text: modelData.label
                            color: root.foreground
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.body
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: modelData.hint
                            color: root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.bodySmall
                            wrapMode: Text.WordWrap
                        }
                    }

                    ToggleSwitch {
                        checked: root.setting(modelData.key, true) === true
                        foreground: root.foreground
                        onToggled: root.setFlag(modelData.key, !checked)
                    }
                }
            }
        }
    }
}
