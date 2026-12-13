pragma Singleton
import QtCore

// Client settings that aren't the server's business (Rex keeps those in
// init.lua). Machine-written, so a plain settings file.
Settings {
    location: StandardPaths.writableLocation(StandardPaths.ConfigLocation) + "/rex-community/settings.ini"

    // Rex's toolbar layouts: "above", "below", "left" (sidebar) or "right".
    property string toolbarLayout: "left"
    property string toolbarBehavior: "always"         // always, hover, hidden
    property bool tabsFillAvailableSpace: false
    property string tabIconColorMode: "always"        // always, active_pane, active_tab, never
    property int tabIconCount: 3                      // 0..5
    property bool sidebarVisible: true
    property real sidebarWidth: 240
    property int sidebarTextSize: 0                   // 0 = system, 11..16 px
    property bool showsNavigationButtons: false
    property string windowControls: "auto"            // auto (not on Hyprland), show, hide
    property bool vimMotionsInSearch: true

    // Appearance & panes.
    property string colorScheme: "auto"               // auto, light, dark
    property string cornerStyle: "rex"                // rex, hyprland
    property bool tintWithTheme: true
    property real chromeOpacity: 1.0                  // sidebar and window background, 0.3..1
    property string paneDensity: "comfortable"        // comfortable, compact
    property int terminalPaddingX: 10
    property int terminalPaddingY: 8
    property bool highlightFocusedPane: false
    property string activePaneBorderColor: "accent"   // accent, foreground, red, green, yellow, blue, magenta, cyan
    property real activePaneBorderOpacity: 0.9
    property string activePaneBorderAnimation: "fade" // fade, instant
    property bool autobalanceSplits: false
    property string animationStyle: "snappy"          // snappy, natural, off
    property string paneHeaderVisibility: "always"    // always, hover, hidden
    property string fadeInactivePanes: "surface"      // off, surface, content, both
    property real inactivePaneFadeStrength: 0.35      // how far an unfocused pane fades, 0..1
    property bool usesInactivePaneStylesInInactiveWindows: true
    property bool focusFollowsMouse: false
    property string floatingTaskbarCorner: "bottom-right" // top-left, top-right, bottom-left, bottom-right

    // Themes. Ignored outside native Omarchy installs.
    property string themeSource: "omarchy"            // omarchy, rex
    property string lightThemeId: "merino-light"
    property string darkThemeId: "merino-dark"
    property bool lightUseExtendedPalette: true
    property bool darkUseExtendedPalette: true

    // Terminal.
    property int fontDelta: 0
    property string terminalFontFamily: ""            // empty = system monospace
    property string terminalFontStyle: ""             // Regular, Light, Medium, etc.
    property int terminalFontWeight: 400              // 100..900
    property int terminalLineHeightPercent: 0         // -20..50
    property real terminalCharacterSpacing: 0         // -2..6 px
    property bool terminalAllowsLigatures: true
    property string terminalBoldItalic: "both"        // both, bold, italic, off
    property bool terminalFontSmoothing: true
    property bool terminalImproveTextContrast: true
    property bool terminalForceThemePalette: false
    property string terminalCursorStyle: "block"      // block, bar, underline
    property string terminalCursorBlinkSpeed: "normal" // off, slow, normal, fast, custom
    property int terminalCursorBlinkIntervalMs: 530
    property bool terminalCursorStyleForced: false
    property bool showsKeySequenceHints: true
    property bool smoothTerminalResizing: true
    property bool terminalCopyOnSelect: false
    property bool terminalCopyAnimation: true
    property string terminalSelectionForeground: "theme" // theme, text, invert
    property string terminalSelectionBackground: "theme" // theme, accent
    property bool terminalSelectionRoundedCorners: true
    property string terminalCustomSchemeLinks: "ask"  // ask, always, never
    property string terminalTrustedSchemes: "[]"      // JSON array of schemes always allowed
    property bool prefersGeneratedTitles: true
    property string terminalStartupCommand: ""

    // General & Remote Hosts.
    property string clientLabel: ""                   // rex.client.label; empty = hostname
    property bool remoteControl: false                // rex.client.remoteControl
    property string sshAgentChoice: "system"          // system, custom, none
    property string sshAgentCustomPath: ""

    // Notifications.
    property string notificationPosition: "bottom-right" // top-left, top-center, top-right, bottom-left, bottom-center, bottom-right
    property bool showsProgramStatusInTabs: true
    property bool showsIdleProgramsInActivity: false
    property bool animateBlockedTabs: true
    property string activityGrouping: "priority"      // priority, session
    property bool showsProgramActivityNotifications: true
    property bool playsProgramActivitySounds: false
    property real programActivitySoundVolume: 0.7
    property string programActivityStatusPrefs: "{}"  // JSON per-status overrides for working/blocked/error/done
    property bool allowsTerminalNotifications: true
    property bool notifyTailscaleSignIn: true
    property bool notifyTailscaleApproval: true
    property bool notifyTailscaleFailures: true

    // Integrations, Shortcuts, Developer & Session state.
    property bool agentsNameSessions: false           // rex.agents.names-sessions
    property string customShortcuts: "{}"             // JSON map: actionName -> shortcut string
    property string leaderShortcuts: "{}"             // JSON map: actionName -> key after the leader
    property bool developerModeEnabled: false
    property string terminalAnchor: "top"             // top, bottom
    property string lastSessionId: ""
    property string collapsedSessions: "[]"
    property bool sidebarShowsActivity: false
    property bool sidebarOnlyOnlineHosts: false
}
