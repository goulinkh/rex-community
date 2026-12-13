import QtQuick
import RexCommunity

// Settings > Themes: Light Mode and Dark Mode horizontal swatch galleries
// matching Rex for Mac (Merino Light/Dark + 39 built-in themes + custom
// themes), extended palette toggles, and Ghostty/iTerm theme import.
Flickable {
    id: page
    signal navigate(string pageId)

    readonly property var allThemes: Theme.themesJson ? JSON.parse(Theme.themesJson) : []
    readonly property var lightThemes: allThemes.filter(t => t.appearance === "light")
    readonly property var darkThemes: allThemes.filter(t => t.appearance === "dark")
    readonly property bool lightActive: !Style.t.omarchy && Style.t.mode === "light"
    readonly property bool darkActive: !Style.t.omarchy && Style.t.mode !== "light"
    property string importPath: ""
    property bool showImportBar: false
    property string importError: ""
    property string importNote: ""
    property string newThemeMode: ""   // "light" or "dark" when creating
    property string newThemeName: ""

    function pickTheme(t) {
        Prefs.themeSource = "rex";
        if (t.appearance === "light") {
            Prefs.lightThemeId = t.id;
            if (Prefs.colorScheme === "dark") Prefs.colorScheme = "light";
            else if (Prefs.colorScheme === "auto" && Style.t.mode !== "light") Prefs.colorScheme = "light";
        } else {
            Prefs.darkThemeId = t.id;
            if (Prefs.colorScheme === "light") Prefs.colorScheme = "dark";
            else if (Prefs.colorScheme === "auto" && Style.t.mode === "light") Prefs.colorScheme = "dark";
        }
    }

    function doImport() {
        const p = importPath.trim();
        if (!p) return;
        importError = "";
        importNote = "";
        const res = JSON.parse(Theme.importThemeFile(p));
        if (res.ok) {
            importPath = "";
            showImportBar = false;
            importNote = "Imported “" + res.name + "” into " + (res.appearance === "light" ? "Light Mode." : "Dark Mode.");
            Prefs.themeSource = "rex";
            if (res.appearance === "light") Prefs.lightThemeId = res.id;
            else Prefs.darkThemeId = res.id;
        } else {
            importError = res.error || "Could not import theme file.";
        }
    }

    function doCreate() {
        const name = newThemeName.trim();
        if (!name) return;
        const baseId = newThemeMode === "light" ? Prefs.lightThemeId : Prefs.darkThemeId;
        const res = JSON.parse(Theme.createCustomTheme(name, baseId));
        if (res.ok) {
            newThemeName = "";
            newThemeMode = "";
            Prefs.themeSource = "rex";
            if (res.appearance === "light") Prefs.lightThemeId = res.id;
            else Prefs.darkThemeId = res.id;
        } else {
            importError = res.error || "Could not create theme.";
        }
    }

    component SwatchCard: Item {
        id: sw
        required property var theme
        required property bool selected
        signal picked()
        signal removed()
        width: 112
        height: 98

        Rectangle {
            id: preview
            width: 112
            height: 74
            radius: Style.r(12)
            color: sw.theme.background
            border.width: sw.selected ? 2.5 : 1
            border.color: sw.selected ? Style.t.accent : Qt.alpha(sw.theme.foreground, 0.18)

            // Top row: Aa, ~/ pill, cursor pill (matching Rex for Mac swatches).
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 12
                spacing: 7
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Aa"
                    color: sw.theme.foreground
                    font.family: Style.monoFont
                    font.pixelSize: 16
                    font.weight: Font.Medium
                    renderType: Text.NativeRendering
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28; height: 22; radius: 5
                    color: sw.theme.selectionBackground || Qt.alpha(sw.theme.foreground, 0.18)
                    Text {
                        anchors.centerIn: parent
                        text: "~/"
                        color: sw.theme.selectionForeground || sw.theme.foreground
                        font.family: Style.monoFont
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 11; height: 22; radius: 3
                    color: sw.theme.cursor || sw.theme.ansi[4]
                }
            }

            // Bottom row: 8 overlapping ANSI palette dots.
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 48
                spacing: -3
                Repeater {
                    model: 8
                    delegate: Rectangle {
                        required property int index
                        width: 13; height: 13; radius: 6.5
                        color: sw.theme.ansi[index] || sw.theme.foreground
                        border.width: 1
                        border.color: Qt.alpha(sw.theme.background, 0.55)
                    }
                }
            }

            // Delete button on hover for custom themes.
            Rectangle {
                visible: !sw.theme.builtin && swMouse.containsMouse
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 4
                width: 18; height: 18; radius: 9
                color: Qt.rgba(0, 0, 0, 0.65)
                Icon { anchors.centerIn: parent; name: "x"; size: 10; color: "#ffffff" }
                MouseArea {
                    anchors.fill: parent
                    onClicked: mouse => { mouse.accepted = true; sw.removed(); }
                }
            }

            MouseArea {
                id: swMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: sw.picked()
            }
        }

        Text {
            y: 80
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: sw.theme.name
            color: sw.selected ? Style.t.text : Style.t.textSecondary
            font.family: Style.uiFont
            font.pixelSize: 11
            font.weight: sw.selected ? Font.DemiBold : Font.Normal
            renderType: Text.NativeRendering
        }
    }

    component ThemeGallery: Column {
        id: gal
        property string heading: ""
        property bool activeMode: false
        property string modeKey: "dark"
        property var themes: []
        property string selectedId: ""
        property bool extendedChecked: true
        signal themePicked(var t)
        signal extendedToggled(bool on)
        signal newRequested()
        width: parent ? parent.width : 400
        spacing: 8

        Item {
            width: parent.width
            height: 20
            Row {
                spacing: 6
                Text {
                    leftPadding: 4
                    text: gal.heading
                    color: Style.t.text
                    font.family: Style.uiFont
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
                Text {
                    visible: gal.activeMode
                    text: "— Active"
                    color: Style.t.textSecondary
                    font.family: Style.uiFont
                    font.pixelSize: 12
                    renderType: Text.NativeRendering
                }
            }
            Item {
                anchors.right: parent.right
                width: newRow.implicitWidth
                height: 20
                Row {
                    id: newRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Icon { anchors.verticalCenter: parent.verticalCenter; name: "circle-plus"; size: 13; color: Style.t.accentText }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "New"
                        color: Style.t.accentText
                        font.family: Style.uiFont
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: gal.newRequested()
                }
            }
        }

        Rectangle {
            width: parent.width
            height: boxCol.implicitHeight
            radius: Style.r(10)
            color: Style.t.container
            border.width: 1
            border.color: Style.t.cardBorder

            Column {
                id: boxCol
                width: parent.width

                Flickable {
                    id: strip
                    width: parent.width
                    height: 126
                    contentWidth: swatchRow.implicitWidth + 28
                    contentHeight: height
                    clip: true
                    flickableDirection: Flickable.HorizontalFlick
                    boundsBehavior: Flickable.StopAtBounds

                    WheelHandler {
                        onWheel: event => {
                            const d = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y;
                            strip.contentX = Math.max(0, Math.min(Math.max(0, strip.contentWidth - strip.width),
                                                                  strip.contentX - d / 2));
                        }
                    }

                    Row {
                        id: swatchRow
                        x: 14
                        y: 12
                        spacing: 10
                        Repeater {
                            model: gal.themes
                            delegate: SwatchCard {
                                required property var modelData
                                theme: modelData
                                selected: !Style.t.omarchy && gal.selectedId === modelData.id
                                onPicked: gal.themePicked(modelData)
                                onRemoved: {
                                    if (Theme.deleteCustomTheme(modelData.id)) {
                                        if (Prefs.lightThemeId === modelData.id) Prefs.lightThemeId = "merino-light";
                                        if (Prefs.darkThemeId === modelData.id) Prefs.darkThemeId = "merino-dark";
                                    }
                                }
                            }
                        }
                    }
                }

                SettingRow {
                    title: "Use extended theme palette"
                    desc: "Use the theme's colors 16–255, or xterm's standard palette when off."
                    SettingSwitch {
                        checked: gal.extendedChecked
                        onToggled: on => gal.extendedToggled(on)
                    }
                }
            }
        }
    }

    contentHeight: column.implicitHeight + 40
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: column
        x: 24
        y: 18
        width: page.width - 48
        spacing: 20

        SettingGroup {
            title: "System Theme"
            visible: !!Style.t.omarchyAvailable
            note: "Picking a Rex theme below turns off Omarchy color sync."
            SettingRow {
                title: "Follow Omarchy theme"
                desc: Prefs.themeSource === "omarchy" && Prefs.colorScheme !== "auto"
                    ? "Paused while Light or Dark is locked in Interface settings."
                    : Style.t.themeName ? "Current: " + Style.t.themeName : "Use the current Omarchy palette."
                Row {
                    spacing: 8
                    SettingButton { text: "Reload"; icon: "refresh-cw"; onClicked: Theme.reload() }
                    SettingSwitch {
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Prefs.themeSource === "omarchy"
                        onToggled: on => {
                            Prefs.themeSource = on ? "omarchy" : "rex";
                            if (on) Prefs.colorScheme = "auto";
                        }
                    }
                }
            }
        }

        // Inline "+ New" theme prompt when clicked.
        SettingGroup {
            visible: page.newThemeMode !== ""
            title: "New " + (page.newThemeMode === "light" ? "Light" : "Dark") + " Theme"
            SettingRow {
                title: "Theme name"
                desc: "Clones the current " + page.newThemeMode + " theme into ~/.config/rex-community/themes/."
                Row {
                    spacing: 6
                    Rectangle {
                        width: 170; height: 28; radius: Style.r(7)
                        color: Style.t.field; border.width: 1
                        border.color: newNameInput.activeFocus ? Qt.alpha(Style.t.accent, 0.8) : Style.t.popoverBorder
                        TextInput {
                            id: newNameInput
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            color: Style.t.text; font.family: Style.uiFont; font.pixelSize: 12; clip: true
                            text: page.newThemeName
                            onTextChanged: page.newThemeName = text
                            onAccepted: page.doCreate()
                            Text { visible: !newNameInput.text; anchors.verticalCenter: parent.verticalCenter
                                   text: "My Theme"; color: Style.t.textPlaceholder; font: newNameInput.font }
                        }
                    }
                    SettingButton { text: "Create"; primary: true; enabled: page.newThemeName.trim() !== ""; onClicked: page.doCreate() }
                    SettingButton { text: "Cancel"; onClicked: { page.newThemeMode = ""; page.newThemeName = ""; } }
                }
            }
        }

        ThemeGallery {
            heading: "Light Mode"
            modeKey: "light"
            activeMode: page.lightActive
            themes: page.lightThemes
            selectedId: Prefs.lightThemeId
            extendedChecked: Prefs.lightUseExtendedPalette
            onThemePicked: t => page.pickTheme(t)
            onExtendedToggled: on => Prefs.lightUseExtendedPalette = on
            onNewRequested: { page.newThemeMode = "light"; page.newThemeName = ""; }
        }

        ThemeGallery {
            heading: "Dark Mode"
            modeKey: "dark"
            activeMode: page.darkActive
            themes: page.darkThemes
            selectedId: Prefs.darkThemeId
            extendedChecked: Prefs.darkUseExtendedPalette
            onThemePicked: t => page.pickTheme(t)
            onExtendedToggled: on => Prefs.darkUseExtendedPalette = on
            onNewRequested: { page.newThemeMode = "dark"; page.newThemeName = ""; }
        }

        SettingGroup {
            title: "Import Theme"
            note: page.importError ? page.importError : page.importNote
            SettingRow {
                title: "Import a Ghostty or iTerm theme file"
                desc: "Themes are matched to an appearance based on their background color."
                SettingButton {
                    text: page.showImportBar ? "Cancel" : "Import"
                    onClicked: { page.showImportBar = !page.showImportBar; page.importError = ""; }
                }
            }
            SettingRow {
                visible: page.showImportBar
                title: "File path"
                desc: "Path to a Ghostty theme file or .itermcolors XML file."
                Row {
                    spacing: 6
                    Rectangle {
                        width: 240; height: 28; radius: Style.r(7)
                        color: Style.t.field; border.width: 1
                        border.color: importInput.activeFocus ? Qt.alpha(Style.t.accent, 0.8) : Style.t.popoverBorder
                        TextInput {
                            id: importInput
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            color: Style.t.text; font.family: Style.uiFont; font.pixelSize: 12; clip: true
                            text: page.importPath
                            onTextChanged: page.importPath = text
                            onAccepted: page.doImport()
                            Text { visible: !importInput.text; anchors.verticalCenter: parent.verticalCenter
                                   text: "/path/to/theme.itermcolors"; color: Style.t.textPlaceholder; font: importInput.font }
                        }
                    }
                    SettingButton { text: "Import"; primary: true; enabled: page.importPath.trim() !== ""; onClicked: page.doImport() }
                }
            }
        }
    }
}
