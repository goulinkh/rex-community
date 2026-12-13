import QtQuick
import QtQuick.Window
import QtQuick.Effects
import RexCommunity
import "Actions.js" as Actions
import "SettingsSchema.js" as Schema
import "Activity.js" as Activity

Window {
    id: root
    width: 1280
    height: 800
    // Room for the sidebar at its narrowest and a usable terminal beside it.
    minimumWidth: 480
    minimumHeight: 320
    visible: true
    // Drawing our own controls: ask for no decorations at all, server-side
    // ones included (KDE would otherwise add a title bar of its own).
    flags: Style.windowControls ? (Qt.Window | Qt.FramelessWindowHint) : Qt.Window
    title: sessionLabel ? sessionLabel + " · Rex Community" : "Rex Community"
    // Our own frame gets GNOME's rounded corners while the window floats:
    // the window turns transparent and windowFrame clips everything to a
    // rounded rectangle. Maximized and fullscreen windows stay square, and
    // so does software rendering, which can't run the mask effect.
    readonly property bool roundedCorners: Style.windowControls && root.visibility === Window.Windowed
                                           && (windowFrame.graphicsApi === GraphicsInfo.OpenGL
                                               || windowFrame.graphicsApi === GraphicsInfo.Vulkan)
    color: roundedCorners ? "transparent" : Style.chromeBackground
    onClosing: close => {
        // Closing via the WM while a `-e` launch failed or never reached Rex
        // exits 1, matching Close / Escape / Enter. Rejecting the default close
        // keeps Qt's quitOnLastWindowClosed from overwriting exit code 1 with 0.
        if (root.launchErrorOpen || Workspace.launchPending) {
            close.accepted = false;
            Qt.exit(1);
        }
    }

    readonly property var view: Workspace.viewJson ? JSON.parse(Workspace.viewJson) : null
    // titleRevision re-reads the blocks so every title follows Settings >
    // Terminal > Titles as soon as it changes.
    property int titleRevision: 0
    readonly property var blocks: titleRevision >= 0 && Workspace.blocksJson ? JSON.parse(Workspace.blocksJson) : ({})
    readonly property var sessions: Workspace.sessionsJson ? JSON.parse(Workspace.sessionsJson) : []
    readonly property string sessionLabel: {
        for (const s of sessions)
            if (s.session_id === Workspace.sessionId) return s.label || "untitled";
        return view && view.label ? view.label : "";
    }

    // Rex's toolbar layouts and visibility behavior.
    readonly property string layoutMode: Prefs.toolbarLayout
    readonly property bool vertical: layoutMode === "left" || layoutMode === "right"
    readonly property bool toolbarHidden: Prefs.toolbarBehavior === "hidden"
    readonly property bool toolbarHoverMode: Prefs.toolbarBehavior === "hover"
    property bool toolbarHovered: false
    property bool toolbarRevealed: false
    readonly property bool toolbarHoverPinned: sidebar.pointerHovered || topBar.pointerHovered
                                               || sessionPicker.visible || Nav.openMenus > 0
    readonly property bool toolbarVisibleNow: toolbarRevealed || (!toolbarHidden && (!toolbarHoverMode || toolbarHovered || toolbarHoverPinned))
    readonly property bool sidebarShown: vertical && Prefs.sidebarVisible && toolbarVisibleNow
    readonly property bool barShown: (!vertical || !Prefs.sidebarVisible) && toolbarVisibleNow
    readonly property bool sidebarTakesSpace: sidebarShown && !toolbarHoverMode && !toolbarHidden
    readonly property bool barTakesSpace: barShown && !toolbarHoverMode && !toolbarHidden
    readonly property bool barAtBottom: layoutMode === "below"
    Timer { id: toolbarHoverHide; interval: 350; onTriggered: root.toolbarHovered = false }

    // Pane focus navigation history (Interface > Window > Show Back and Forward buttons).
    property var navHistory: []
    property int navIndex: -1
    property bool navJumping: false
    readonly property bool canNavBack: navIndex > 0
    readonly property bool canNavForward: navIndex >= 0 && navIndex < navHistory.length - 1
    Timer { id: navJumpReset; interval: 250; onTriggered: root.navJumping = false }
    function blockExists(sessionId, windowId, blockId) {
        for (const s of sessions) {
            if (s.session_id !== sessionId) continue;
            for (const w of s.windows || []) {
                if (w.window_id !== windowId) continue;
                if ((w.block_ids || []).indexOf(blockId) >= 0 || w.focused_block_id === blockId)
                    return true;
            }
        }
        return false;
    }
    function pruneNavHistory() {
        if (!navHistory.length || !sessions.length) return;
        const kept = [];
        let newIndex = -1;
        for (let i = 0; i < navHistory.length; i++) {
            const e = navHistory[i];
            if (!blockExists(e.sessionId, e.windowId, e.blockId)) continue;
            const prev = kept.length ? kept[kept.length - 1] : null;
            if (prev && prev.sessionId === e.sessionId && prev.windowId === e.windowId && prev.blockId === e.blockId) {
                if (i <= navIndex) newIndex = kept.length - 1;
                continue;
            }
            kept.push(e);
            if (i <= navIndex) newIndex = kept.length - 1;
        }
        if (kept.length !== navHistory.length || newIndex !== navIndex) {
            navHistory = kept;
            navIndex = kept.length ? Math.max(0, Math.min(newIndex, kept.length - 1)) : -1;
        }
    }
    onSessionsChanged: Qt.callLater(pruneNavHistory)
    function recordNavFocus() {
        if (navJumping || !Workspace.sessionId || !view || !view.active_window_id) return;
        const blockId = panes.focusedBlockId || "";
        if (!blockId) return;
        const cur = navIndex >= 0 && navIndex < navHistory.length ? navHistory[navIndex] : null;
        if (cur && cur.sessionId === Workspace.sessionId && cur.windowId === view.active_window_id && cur.blockId === blockId)
            return;
        const next = navHistory.slice(0, navIndex + 1);
        next.push({ sessionId: Workspace.sessionId, windowId: view.active_window_id, blockId: blockId });
        if (next.length > 50) next.shift();
        navHistory = next;
        navIndex = next.length - 1;
    }
    function jumpNav(idx) {
        if (idx < 0 || idx >= navHistory.length) return;
        const entry = navHistory[idx];
        if (!blockExists(entry.sessionId, entry.windowId, entry.blockId)) {
            pruneNavHistory();
            return;
        }
        navJumping = true;
        navIndex = idx;
        navJumpReset.restart();
        if (entry.sessionId !== Workspace.sessionId || !view || entry.windowId !== view.active_window_id)
            Nav.focusWindow(entry.sessionId, entry.windowId);
        if (entry.blockId) {
            if (entry.sessionId === Workspace.sessionId && view && entry.windowId === view.active_window_id)
                panes.requestFocus(entry.blockId, true);
            else
                Workspace.focusBlock(entry.blockId);
        }
    }
    function navBack() {
        pruneNavHistory();
        if (canNavBack) jumpNav(navIndex - 1);
    }
    function navForward() {
        pruneNavHistory();
        if (canNavForward) jumpNav(navIndex + 1);
    }

    readonly property var shortcutOverrides: {
        try { return JSON.parse(Prefs.customShortcuts || "{}"); }
        catch (e) { return {}; }
    }
    readonly property var claimedChords: {
        const m = {};
        for (const k in shortcutOverrides) {
            for (const seq of Actions.expandShortcut(shortcutOverrides[k])) {
                const ck = Actions.chordKey(seq);
                if (ck) m[ck] = k;
            }
        }
        return m;
    }
    function chordClaimed(seq) {
        return !!claimedChords[Actions.chordKey(seq)];
    }
    readonly property var leaderOverrides: {
        try { return JSON.parse(Prefs.leaderShortcuts || "{}"); }
        catch (e) { return {}; }
    }
    // The leader's chord: Ctrl+Space unless Settings > Shortcuts gave it
    // another, and empty when it has none.
    readonly property string leaderChord: sequencesFor("client.leader", ["Ctrl+Space"])[0] || ""
    readonly property var builtinShortcutActions: ({
        "client.leader": true,
        "client.palette.toggle": true, "client.settings": true, "client.window.fullscreen.toggle": true,
        "session.switch": true, "session.new": true, "session.next": true, "session.previous": true,
        "session.refresh": true,
        "client.tab.new": true, "client.tab.close": true, "client.tab.next": true, "client.tab.previous": true,
        "client.tab.move.backward": true, "client.tab.move.forward": true,
        "pane.close": true, "pane.split.right": true, "pane.split.down": true, "pane.split.left": true,
        "pane.split.up": true, "pane.split.auto": true, "pane.zoom": true, "pane.balance": true,
        "client.undo_close": true, "pane.copy": true, "pane.paste": true,
        "pane.float": true, "pane.new_floating": true, "pane.minimize_floating": true, "pane.minimize_all_floating": true,
        "pane.move.left": true, "pane.move.right": true, "pane.move.up": true, "pane.move.down": true,
        "pane.focus.left": true, "pane.focus.right": true, "pane.focus.up": true, "pane.focus.down": true,
        "pane.focus_next": true, "pane.focus_previous": true,
        "client.navigate.back": true, "client.navigate.forward": true,
        "client.scroll.page_up": true, "client.scroll.page_down": true,
        "client.sidebar.activity.toggle": true, "client.sidebar.filter.focus": true,
        "client.tab_style.toggle": true, "client.sidebar.toggle": true, "client.toolbar.reveal": true,
        "client.font.increase": true, "client.font.decrease": true, "client.font.reset": true
    })
    function sequencesFor(actionName, defaults) {
        if (Object.prototype.hasOwnProperty.call(shortcutOverrides, actionName)) {
            const v = shortcutOverrides[actionName];
            return v ? Actions.expandShortcut(v) : [];
        }
        const list = Array.isArray(defaults) ? defaults : [defaults];
        return list.filter(s => !claimedChords[Actions.chordKey(s)]);
    }

    function syncTheme() {
        Theme.setThemeConfig(JSON.stringify({
            // Qt reads the desktop's preference (GNOME's through the portal).
            systemMode: Qt.styleHints.colorScheme === Qt.ColorScheme.Light ? "light" : "dark",
            colorScheme: Prefs.colorScheme || "auto",
            followOmarchy: Prefs.themeSource !== "rex",
            lightId: Prefs.lightThemeId || "merino-light",
            darkId: Prefs.darkThemeId || "merino-dark",
            tintWithTheme: Prefs.tintWithTheme,
            lightExtended: Prefs.lightUseExtendedPalette,
            darkExtended: Prefs.darkUseExtendedPalette
        }));
    }

    function statusChannelEnabled(statusKey, channel) {
        const defaults = {
            working: { tabs: true, notifications: false, sound: false },
            blocked: { tabs: true, notifications: true, sound: true },
            error:   { tabs: true, notifications: true, sound: true },
            done:    { tabs: true, notifications: true, sound: true }
        };
        let parsed = {};
        try { parsed = JSON.parse(Prefs.programActivityStatusPrefs || "{}"); } catch (e) {}
        const merged = Object.assign({}, defaults[statusKey] || {}, parsed[statusKey] || {});
        return !!merged[channel];
    }

    property string pendingExternalLink: ""
    property string pendingExternalScheme: ""
    function isStandardScheme(scheme) {
        return scheme === "http" || scheme === "https" || scheme === "mailto" || scheme === "file" || scheme === "";
    }
    function isTrustedScheme(scheme) {
        try {
            const list = JSON.parse(Prefs.terminalTrustedSchemes || "[]");
            return list.indexOf(scheme) >= 0;
        } catch (e) { return false; }
    }
    function trustScheme(scheme) {
        let list = [];
        try { list = JSON.parse(Prefs.terminalTrustedSchemes || "[]"); } catch (e) {}
        if (scheme && list.indexOf(scheme) < 0) {
            list.push(scheme);
            Prefs.terminalTrustedSchemes = JSON.stringify(list);
        }
    }

    readonly property real fontSize: Math.max(7, Style.t.monoSize + Prefs.fontDelta)
    // The font size's range, as a change from the theme's size: Settings'
    // range, but never below the 7 px the terminal draws at least.
    readonly property int minFontDelta: Math.max(-8, 7 - Style.t.monoSize)
    readonly property int maxFontDelta: 24
    function setFontDelta(d) {
        const n = Math.round(Number(d));
        if (isFinite(n)) Prefs.fontDelta = Math.max(minFontDelta, Math.min(maxFontDelta, n));
    }
    readonly property bool launchErrorOpen: Workspace.launchError !== ""
    // While an overlay owns the keyboard, panes don't take focus from the
    // pointer and the workspace shortcuts stay quiet.
    // The picker counts from the moment it starts opening (`visible`), not
    // once its animation ends (`opened`): it has the keyboard by then.
    readonly property bool modalOpen: commandPalette.open || settingsWindow.open || hostSheet.open || sessionPicker.visible
                                      || pasteConfirm.open || launchErrorOpen || pendingExternalLink !== ""
                                      || switchPending
    // Shortcuts wait too while the leader waits for its key, which goes to
    // the leader instead (a chord with Ctrl or Alt just ends it), or while a
    // context menu handles its own shortcuts.
    readonly property bool shortcutsOff: modalOpen || leaderActive || Nav.openMenus > 0
    // The full-window overlays also take the pointer off the panes.
    readonly property bool overlayOpen: commandPalette.open || settingsWindow.open || hostSheet.open || launchErrorOpen || pendingExternalLink !== ""
    // The keyboard is in a terminal (not the sidebar filter or a field),
    // so terminal paste and program clipboard writes apply.
    readonly property bool terminalFocused: activeFocusItem instanceof TerminalItem
    readonly property bool activeTerminalAltScreen: terminalFocused && !!activeFocusItem.alternateScreen
    // That terminal's block: the pane the keyboard is in now, which can be
    // ahead of Rex's focus (a click it hasn't confirmed yet).
    readonly property string keyboardBlockId: terminalFocused ? activeFocusItem.blockId : ""
    // When an overlay closes, the keyboard goes to the topmost one still
    // open, else back to the focused pane.
    // An overlay taking the keyboard cancels a waiting leader, so a key typed
    // after it closes goes to the program, not to a leader action.
    // Opening one (the palette, Settings, a picker) is using the window,
    // however it was opened.
    onModalOpenChanged: if (modalOpen) { leaderActive = false; leaderTimeout.stop(); Nav.engaged = true; topBar.closeActivity(); }
    // So does anything else taking the keyboard from the terminal that armed
    // it (Activity, a menu, another pane): the leader only waits on that
    // terminal's next key.
    onActiveFocusItemChanged: {
        // A field taking the keyboard (the sidebar filter) is using the window.
        if (activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit) Nav.engaged = true;
        if (leaderActive && activeFocusItem !== leaderTerminal) {
            leaderActive = false;
            leaderTimeout.stop();
        }
        // The pane with the keyboard closed (or its tab went away) and Rex's
        // focused pane didn't change, so nothing else hands it on: back to
        // the panes.
        if (activeFocusItem === contentItem && !modalOpen) Qt.callLater(() => {
            if (root.activeFocusItem === root.contentItem && !root.modalOpen) root.refocus();
        });
    }

    // While another tab or session is on its way in, the keyboard waits
    // here: Rex's view arrives a moment after the request, and keys typed
    // in between mustn't reach the tab being left. Shortcuts and pane focus
    // wait too (modalOpen), so nothing acts on the old tab either. It's
    // released when the requested tab shows, or after a few seconds if it
    // never does.
    property var pendingSwitch: null
    readonly property bool switchPending: pendingSwitch !== null
    Item {
        id: keyPark
        Keys.onPressed: event => event.accepted = true
    }
    Timer { id: parkTimeout; onTriggered: root.endSwitch() }
    // Moves between panes in the tab on screen need no hold: keys go to
    // the session's focused pane as Rex has it, in order behind the move.
    function parkKeyboard(sessionId, windowId) {
        Nav.engaged = true;
        const s = Workspace.sessionId, w = view ? view.active_window_id : "";
        const prev = pendingSwitch;
        // Already there: nothing to wait for. Unless another move is still
        // on its way: then this one, back here, is the target now.
        if (!prev && (windowId ? (sessionId === s && windowId === w) : (sessionId !== "" && sessionId === s))) return;
        const f = root.activeFocusItem;
        pendingSwitch = { session: sessionId, window: windowId, fromSession: s, fromWindow: w,
                          restore: prev ? prev.restore
                                 : f && !root.terminalFocused && f !== root.contentItem ? f : null };
        keyPark.forceActiveFocus();
        parkTimeout.interval = windowId || sessionId ? 5000 : 2000;
        parkTimeout.restart();
    }
    function checkSwitch() {
        const p = pendingSwitch;
        if (!p) return;
        const s = Workspace.sessionId, w = view ? view.active_window_id : "";
        // Arrived: the requested tab, or for an unknown target any other tab,
        // and in every case a real one (a session's view can be empty for a
        // moment while it loads).
        const arrived = w !== "" && (p.window ? (s === p.session && w === p.window)
                      : p.session ? s === p.session
                      : (s !== p.fromSession || w !== p.fromWindow));
        if (arrived) endSwitch();
    }
    function endSwitch() {
        const p = pendingSwitch;
        if (!p) return;
        pendingSwitch = null;
        parkTimeout.stop();
        // Not if something took the keyboard meanwhile (Settings, say).
        if (!keyPark.focus) return;
        // Back to the field that had the keyboard (a sheet's address, say)
        // if it's still there, and the new tab's pane leaves it there;
        // else to the panes.
        if (p.restore && p.restore.visible && p.restore.enabled && !inClosedOverlay(p.restore)) {
            p.restore.forceActiveFocus();
            restoreHold.restart();
        } else {
            Qt.callLater(() => { if (keyPark.focus) refocus(); });
        }
    }
    Timer { id: restoreHold; interval: 150 }
    // Inside an overlay that has closed (or is fading out): the palette a
    // session switch dismissed, say.
    function inClosedOverlay(item) {
        for (let p = item; p; p = p.parent) {
            if (p === commandPalette) return !commandPalette.open;
            if (p === settingsWindow) return !settingsWindow.open;
            if (p === hostSheet) return !hostSheet.open;
            if (p === sessionPicker) return !sessionPicker.visible;
            if (p === pasteConfirm) return !pasteConfirm.open;
        }
        return false;
    }
    Binding { target: Nav; property: "pending"; value: root.switchPending }
    Connections {
        target: Nav
        function onSwitching(sessionId, windowId) { topBar.closeActivity(); root.parkKeyboard(sessionId, windowId); }
        function onActionRequested(name, args) { root.run(name, args); }
        function onKeyHeld(key, scan) { clipboardProbe.swallowHeldKey(key, scan); }
    }
    function refocus() {
        if (launchErrorOpen) { launchErrorCard.forceActiveFocus(); return; }
        if (pendingExternalLink !== "") { linkConfirmCard.forceActiveFocus(); return; }
        if (pasteConfirm.open) { pasteConfirm.refocus(); return; }
        if (hostSheet.open) return;
        if (settingsWindow.open) settingsWindow.refocus();
        else if (commandPalette.open) commandPalette.refocus();
        else if (!root.modalOpen) panes.focusActive();
    }
    property bool leaderActive: false

    Component.onCompleted: {
        root.syncTheme();
        Workspace.setRemoteControl(Prefs.remoteControl);
        Workspace.setAutobalanceSplits(Prefs.autobalanceSplits);
        Workspace.setStartupCommand(Prefs.terminalStartupCommand);
        Workspace.setSshAgent(Prefs.sshAgentChoice, Prefs.sshAgentCustomPath);
        Actions.preferGenerated = Prefs.prefersGeneratedTitles;
        Workspace.start(Prefs.lastSessionId, Prefs.clientLabel || "");
        Workspace.setTerminalTheme(JSON.stringify(Style.t.terminalTheme));
    }
    Connections {
        target: Theme
        function onTokensJsonChanged() { Workspace.setTerminalTheme(JSON.stringify(Style.t.terminalTheme)); }
    }
    // The Auto color scheme follows the desktop switching light and dark.
    Connections {
        target: Qt.styleHints
        function onColorSchemeChanged() { root.syncTheme(); }
    }
    Connections {
        target: Prefs
        function onRemoteControlChanged() { Workspace.setRemoteControl(Prefs.remoteControl); }
        function onAutobalanceSplitsChanged() { Workspace.setAutobalanceSplits(Prefs.autobalanceSplits); }
        function onTerminalStartupCommandChanged() { Workspace.setStartupCommand(Prefs.terminalStartupCommand); }
        function onColorSchemeChanged() { root.syncTheme(); }
        function onThemeSourceChanged() { root.syncTheme(); }
        function onLightThemeIdChanged() { root.syncTheme(); }
        function onDarkThemeIdChanged() { root.syncTheme(); }
        function onTintWithThemeChanged() { root.syncTheme(); }
        function onLightUseExtendedPaletteChanged() { root.syncTheme(); }
        function onDarkUseExtendedPaletteChanged() { root.syncTheme(); }
        function onSshAgentChoiceChanged() { Workspace.setSshAgent(Prefs.sshAgentChoice, Prefs.sshAgentCustomPath); }
        function onSshAgentCustomPathChanged() { Workspace.setSshAgent(Prefs.sshAgentChoice, Prefs.sshAgentCustomPath); }
        function onPrefersGeneratedTitlesChanged() {
            Actions.preferGenerated = Prefs.prefersGeneratedTitles;
            root.titleRevision++;
        }
        function onClientLabelChanged() { Workspace.call("client.set_label", JSON.stringify({ label: Prefs.clientLabel })); }
        function onToolbarBehaviorChanged() { root.toolbarRevealed = false; }
    }
    Connections {
        target: Workspace
        // Not a fallback shown while the remembered session's host is still
        // coming up: only once the user uses what's shown.
        function onSessionIdChanged() { if (Workspace.sessionId && Nav.engaged) Prefs.lastSessionId = Workspace.sessionId; }
        function onPerformRequested(hostKey, json) { root.performFor(hostKey, json); }
        // A program copied (OSC 52). It reaches the clipboard only while
        // you're in that pane: the window active, nothing over the panes,
        // and the pane still the focused one when the copy arrives.
        function onClipboardWritten(blockId, text) {
            if (root.active && !root.modalOpen && root.terminalFocused && blockId === root.keyboardBlockId)
                clipboardProbe.copyText(text);
        }
        // A Ctrl+clicked link, forwarded first when it was a remote host's
        // localhost link.
        function onLinkReady(hostKey, url, original, forwarded, error) {
            if (error) {
                linkNotice.failure("Couldn't open " + original + ": " + error);
                return;
            }
            const m = String(url).match(/^([a-zA-Z][a-zA-Z0-9+.-]*):/);
            const scheme = m ? m[1].toLowerCase() : "";
            if (!root.isStandardScheme(scheme) && !root.isTrustedScheme(scheme)) {
                if (Prefs.terminalCustomSchemeLinks === "never") {
                    linkNotice.failure("Blocked " + scheme + ":// link (Settings > Terminal > Links)");
                    return;
                }
                if (Prefs.terminalCustomSchemeLinks === "ask") {
                    root.pendingExternalLink = url;
                    root.pendingExternalScheme = scheme;
                    return;
                }
            }
            if (!Qt.openUrlExternally(url)) {
                linkNotice.failure("Couldn't open " + url);
                return;
            }
            if (forwarded) {
                const host = Remote.host(hostKey);
                linkNotice.forwarded(host ? host.label : "the host", original, url);
            }
        }
    }
    Connections {
        target: Remote
        function onHostSheetRequested(host) { hostSheet.show(host); }
    }

    // Another client's `client.perform` (such as `rex do` aimed at this
    // client's label): run the action if it's one of ours and answer right
    // away, since the caller is waiting and later requests queue behind it.
    function performFor(hostKey, json) {
        let r = {};
        try { r = JSON.parse(json); } catch (e) { return; }
        if (!Prefs.remoteControl) {
            Workspace.callHost(hostKey, "client.reply", JSON.stringify({
                call_id: r.call_id,
                error: { code: "refused", message: "Remote Control is turned off in Settings > General" }
            }));
            return;
        }
        const name = r.action || "";
        const args = Object.assign({}, r.args || {});
        if (r.session_id && !args.session_id) args.session_id = r.session_id;
        if (r.block_id && !args.block_id) args.block_id = r.block_id;
        let error = null;
        if (name === "session.select") {
            // The target the arguments name wins over the request's own
            // session (`-s`); by id anywhere, by label on the asking host first.
            const given = r.args || {};
            const want = given.session_id || given.session || given.id || given.label || r.session_id || "";
            const s = sessions.find(x => x.session_id === want)
                   || sessions.find(x => x.label === want && x.host === hostKey)
                   || sessions.find(x => x.label === want);
            if (s) Nav.switchSession(s.session_id);
            else error = { code: "not_found", message: "No session " + want };
        } else if (Schema.rowForAction(name) && args.value !== undefined) {
            // A setting with a value to set: set it.
            run(name, args);
        } else if (Actions.list.some(a => a.name === name && a.page)) {
            // One that opens a palette page (Connect to Host…) opens it.
            commandPalette.show(Actions.list.find(a => a.name === name).page, args.session_id || "");
        } else if (Actions.list.some(a => a.name === name) || Schema.rowForAction(name)) {
            // A new session is made on the host that asked, unless it names one.
            if (name === "session.new" && !args.host) args.host = hostKey;
            run(name, args);
        } else {
            error = { code: "not_supported", message: "Rex Community Client has no action " + name };
        }
        const reply = error ? { call_id: r.call_id, error: error } : { call_id: r.call_id, result: null };
        Workspace.callHost(hostKey, "client.reply", JSON.stringify(reply));
    }

    // Desktop notifications: program status (OSC 7501) while Rex Community Client is
    // in the background, and OSC 9 / OSC 777 from terminals. Clicking one
    // raises the window, opens its tab, and focuses its pane.
    function tabOf(blockId) {
        for (const s of sessions)
            for (const w of s.windows || [])
                if ((w.block_ids || []).indexOf(blockId) >= 0 || w.focused_block_id === blockId)
                    return { session: s, window: w };
        return null;
    }
    function windowExists(sessionId, windowId) {
        for (const s of sessions) {
            if (s.session_id !== sessionId) continue;
            for (const w of s.windows || [])
                if (w.window_id === windowId) return true;
        }
        return false;
    }
    function notifyFor(blockId, title, body) {
        if (!Notifier.available) return;
        const tab = tabOf(blockId);
        Notifier.send(title, body, tab ? tab.session.session_id : "", tab ? tab.window.window_id : "", blockId || "");
    }
    // Blocked or failed tabs you haven't looked at since they changed; the
    // eye shows a dot while there are any. Looking at a tab (it's the one on
    // screen, with the window active) marks its current status seen, and a
    // newer update lights it again.
    property var seenActivity: ({})
    // Each blocked or failed status on its own, not one per tab, so a newer
    // status in a visible pane can't hide an older one in a hidden pane.
    readonly property var unseenAttention: {
        const seen = seenActivity;
        const out = [];
        for (const sess of sessions) {
            for (const w of sess.windows || []) {
                for (const id of w.block_ids || []) {
                    const statuses = blocks[id] && blocks[id].statuses ? blocks[id].statuses : {};
                    for (const sid in statuses) {
                        const r = statuses[sid];
                        if (!r || (r.state !== "blocked" && r.state !== "error")) continue;
                        const key = id + "|" + sid + "|" + r.state + "|" + (r.updated_at || "");
                        if (!seen[key])
                            out.push({ key: key, sessionId: sess.session_id, windowId: w.window_id, blockId: id });
                    }
                }
            }
        }
        return out;
    }
    function isUnread(blockId, statusId, r) {
        if (!r || (r.state !== "blocked" && r.state !== "error")) return false;
        return !seenActivity[blockId + "|" + statusId + "|" + r.state + "|" + (r.updated_at || "")];
    }
    function markSeen() {
        // Covered by Settings, the palette or a sheet, the pane isn't seen.
        if (!root.active || !view || root.overlayOpen) return;
        let changed = false;
        const next = Object.assign({}, seenActivity);
        for (const e of unseenAttention) {
            // Its own pane has to be showing: not zoomed past or minimized.
            if (e.sessionId === Workspace.sessionId && e.windowId === view.active_window_id && panes.hasBlock(e.blockId)) {
                next[e.key] = true;
                changed = true;
            }
        }
        if (changed) seenActivity = next;
    }
    onUnseenAttentionChanged: Qt.callLater(markSeen)
    onViewChanged: { checkSwitch(); Qt.callLater(markSeen); Qt.callLater(recordNavFocus); }
    onActiveChanged: Qt.callLater(markSeen)
    onOverlayOpenChanged: Qt.callLater(markSeen)

    property var seenStates: null   // "block/status id" -> state, once loaded
    onBlocksChanged: {
        const next = {};
        const changed = [];
        for (const id in blocks) {
            const statuses = blocks[id] && blocks[id].statuses ? blocks[id].statuses : {};
            for (const sid in statuses) {
                const r = statuses[sid];
                if (!r || !r.state) continue;
                const key = id + "/" + sid;
                next[key] = r.state;
                if (seenStates && seenStates[key] !== r.state && ["blocked", "error", "done"].indexOf(r.state) >= 0)
                    changed.push({ blockId: id, record: r });
            }
        }
        seenStates = next;
        for (const c of changed) {
            const st = c.record.state;
            if (Prefs.playsProgramActivitySounds && root.statusChannelEnabled(st, "sound"))
                Notifier.playSound(st, Prefs.programActivitySoundVolume);
            if (!Prefs.showsProgramActivityNotifications || root.active || !root.statusChannelEnabled(st, "notifications"))
                continue;
            const tab = tabOf(c.blockId);
            const title = tab ? Actions.tabTitle(tab.window, blocks) : Actions.displayTitle(blocks[c.blockId] || {});
            const e = { state: st, kind: c.record.kind || "",
                        progress: c.record.progress === undefined ? null : c.record.progress };
            const msg = c.record.msg || c.record.title || "";
            notifyFor(c.blockId, title || "Rex Community", Activity.stateLabel(e) + (msg ? ": " + msg : ""));
        }
    }

    // Tailscale state system notifications (Settings > Notifications > System Notifications).
    property string lastTailscaleState: ""
    property string lastTailscaleError: ""
    Connections {
        target: Remote
        function onTailscaleChanged() {
            const ts = Remote.tailscale;
            if (!ts || !Notifier.available) return;
            const st = ts.state || "";
            const err = ts.error || "";
            if (st !== root.lastTailscaleState) {
                if (st === "needs_login" && Prefs.notifyTailscaleSignIn)
                    Notifier.send("Tailscale sign-in required", "Open Settings > Server to finish signing in.", "", "", "");
                else if (st === "needs_machine_approval" && Prefs.notifyTailscaleApproval)
                    Notifier.send("Tailscale device approval needed", "A tailnet administrator must approve this computer.", "", "", "");
                root.lastTailscaleState = st;
            }
            if (err && err !== root.lastTailscaleError && Prefs.notifyTailscaleFailures) {
                Notifier.send("Tailscale error", err, "", "", "");
            }
            root.lastTailscaleError = err;
        }
    }
    Connections {
        target: Notifier
        function onTerminalNotified(blockId, title, body) {
            if (!Prefs.allowsTerminalNotifications) return;
            // Not while you're looking at it.
            if (root.active && panes.hasBlock(blockId)) return;
            notifyFor(blockId, title || Actions.displayTitle(root.blocks[blockId] || {}) || "Rex Community", body);
        }
        function onActivated(sessionId, windowId, blockId, activationToken) {
            Notifier.activateWindow(root, activationToken);
            const liveTab = blockId ? root.tabOf(blockId) : null;
            const targetSession = liveTab ? liveTab.session.session_id : sessionId;
            const targetWindow = liveTab ? liveTab.window.window_id : windowId;
            if (!targetSession || !targetWindow || !root.windowExists(targetSession, targetWindow))
                return;
            if (sessionPicker.visible) sessionPicker.close();
            if (commandPalette.open) commandPalette.hide();
            if (settingsWindow.open) settingsWindow.hide();
            topBar.closeActivity();
            const onTargetTab = targetSession === Workspace.sessionId && !!root.view
                                && targetWindow === root.view.active_window_id;
            if (!onTargetTab || root.switchPending) {
                Nav.focusWindow(targetSession, targetWindow);
                // Don't hand focus back to a sidebar field once the target tab lands.
                if (root.pendingSwitch) root.pendingSwitch.restore = null;
                if (liveTab && blockId) Workspace.focusBlock(blockId);
                return;
            }
            if (liveTab && blockId) {
                panes.requestFocus(blockId, true);
                const card = panes.cardFor(blockId);
                if (card) card.takeFocus();
                else panes.forceActiveFocus();
            } else {
                panes.focusActive();
            }
        }
    }

    // The window's own color as an item too, so a grab of the content (the
    // --screenshot hook) shows it rather than black.
    Rectangle { anchors.fill: parent; color: root.color; z: -1 }

    // Actions the client performs itself; everything else goes to the server.
    Connections {
        target: Nav
        function onEngagedChanged() {
            if (!Nav.engaged) return;
            Workspace.markEngaged();
            if (Workspace.sessionId) Prefs.lastSessionId = Workspace.sessionId;
        }
    }
    function run(name, args) {
        Nav.engaged = true;
        if (name !== "client.sidebar.activity.toggle"
            && name !== "client.sidebar.activity.by_session"
            && name !== "client.sidebar.activity.by_priority") {
            topBar.closeActivity();
        }
        switch (name) {
        case "client.palette.toggle": sessionPicker.close(); settingsWindow.hide(); commandPalette.toggle(); return;
        case "client.window.fullscreen.toggle":
            root.visibility = root.visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen;
            return;
        case "session.switch": openSessionPicker(); return;
        case "session.collapse":
        case "session.expand":
        case "session.collapse_others": {
            const sid = (args && args.session_id) || Workspace.sessionId;
            if (!sid) return;
            let list = [];
            try { list = JSON.parse(Prefs.collapsedSessions || "[]"); } catch (e) {}
            if (name === "session.collapse") {
                if (list.indexOf(sid) < 0) list.push(sid);
            } else if (name === "session.expand") {
                list = list.filter(x => x !== sid);
            } else {
                list = root.sessions.map(x => x.session_id).filter(x => x !== sid);
            }
            Prefs.collapsedSessions = JSON.stringify(list);
            return;
        }
        case "client.sidebar.toggle":
            if (vertical) Prefs.sidebarVisible = !Prefs.sidebarVisible;
            else { Prefs.toolbarLayout = "left"; Prefs.sidebarVisible = true; }
            return;
        case "client.sidebar.filter.focus":
            if (!vertical) Prefs.toolbarLayout = "left";
            Prefs.sidebarVisible = true;
            if (toolbarHidden || toolbarHoverMode) root.toolbarRevealed = true;
            sidebar.focusFilter();
            return;
        case "client.toolbar.reveal":
            if (toolbarHidden || toolbarHoverMode) root.toolbarRevealed = !root.toolbarRevealed;
            else if (vertical) Prefs.sidebarVisible = !Prefs.sidebarVisible;
            return;
        case "client.appearance.switch_mode":
            Prefs.colorScheme = Style.t.mode === "dark" ? "light" : "dark";
            return;
        case "client.tab_style.toggle":
            Prefs.toolbarLayout = vertical ? "above" : "left";
            Prefs.sidebarVisible = true;
            return;
        case "client.settings": sessionPicker.close(); settingsWindow.toggle(args && args.page ? args.page : ""); return;
        case "client.font.increase": setFontDelta(Math.max(minFontDelta, Prefs.fontDelta) + 1); return;
        case "client.font.decrease": setFontDelta(Prefs.fontDelta - 1); return;
        case "client.font.reset": Prefs.fontDelta = 0; return;
        case "client.theme.reload": Theme.reload(); return;
        case "client.navigate.back": navBack(); return;
        case "client.navigate.forward": navForward(); return;
        case "pane.copy": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            if (block && clipboardProbe.copyBlockSelection(block))
                panes.flashCopy(block);
            return;
        }
        case "pane.paste": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            const text = clipboardProbe.clipboardText();
            if (block && text) panes.paste(block, text, true);
            return;
        }
        case "pane.copy_id": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            if (block) clipboardProbe.copyText(block);
            return;
        }
        case "client.scroll.page_up": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            if (block) panes.scrollBlockPages(block, -1);
            return;
        }
        case "client.scroll.page_down": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            if (block) panes.scrollBlockPages(block, 1);
            return;
        }
        case "client.scroll.to_bottom": {
            const block = (args && args.block_id) || root.keyboardBlockId || panes.focusedBlockId;
            if (block) panes.scrollBlockToBottom(block);
            return;
        }
        case "client.sidebar.activity.toggle":
            if (sidebarShown) Prefs.sidebarShowsActivity = !Prefs.sidebarShowsActivity;
            else topBar.toggleActivity();
            return;
        case "client.sidebar.activity.by_session": Prefs.activityGrouping = "session"; return;
        case "client.sidebar.activity.by_priority": Prefs.activityGrouping = "priority"; return;
        case "client.host.add": Remote.addHost(); return;
        case "client.host.reconnect": Workspace.retryHost(Workspace.hostKey); return;
        case "server.tailscale.login": Remote.tailscaleSignIn(); return;
        case "server.tailscale.enable": Remote.tailscaleCall(name, { allow_tailnet_members: false, hostname: Workspace.defaultTailscaleHostname || undefined }); return;
        case "server.tailscale.disable":
        case "server.tailscale.logout": Remote.tailscaleCall(name, {}); return;
        case "server.tailscale.copy_address":
            if (Remote.tailscale && Remote.tailscale.https && Remote.tailscale.https.url)
                clipboardProbe.copyText(Remote.tailscale.https.url);
            return;
        }
        // Settings commands: switches flip, an explicit value sets, and the
        // rest open Settings at their page.
        const setting = name.startsWith("client.setting.") ? Schema.rowForAction(name) : null;
        if (setting) {
            if (args && args.value !== undefined && setting.key === "fontDelta") setFontDelta(args.value);
            else if (args && args.value !== undefined) Prefs[setting.key] = args.value;
            else if (setting.control === "switch") Prefs[setting.key] = !Prefs[setting.key];
            else settingsWindow.show(setting.page);
            return;
        }
        // A directional move to a pane on screen happens here, as a click
        // would: the keyboard (and Copy, and the selection) move with it at
        // once, and Rex hears it before any key that follows. Otherwise
        // (zoomed, wrapping, nothing that way) Rex decides.
        if (name.startsWith("pane.focus.") && !(args && (args.block_id || args.window_id || args.wrap))) {
            const to = panes.neighbourOf(root.keyboardBlockId || panes.focusedBlockId, name.slice(11));
            const card = to ? panes.cardFor(to) : null;
            if (card) {
                panes.requestFocus(to, true);
                card.takeFocus();
                return;
            }
        }
        // Anything else on a pane is Rex's to resolve, focus included.
        if (name.startsWith("pane.") || name === "client.undo_close") panes.dropPendingFocus();
        // A split from a shortcut is checked for room by the action itself,
        // against the pane it resolves once earlier moves land; the pane's
        // own buttons check their pane first.
        // Moving to (or making) another tab or session by shortcut: hold
        // the keyboard until it shows, so keys don't reach the one leaving.
        // Where the target can be worked out, a move that changes nothing
        // holds nothing.
        const tabs = view && view.windows ? view.windows : [];
        const at = tabs.findIndex(w => view && w.window_id === view.active_window_id);
        if ((name === "client.tab.next" || name === "client.tab.previous") && tabs.length > 1 && at >= 0) {
            const to = tabs[(at + (name === "client.tab.next" ? 1 : tabs.length - 1)) % tabs.length];
            parkKeyboard(Workspace.sessionId, to.window_id);
        } else if (name === "client.tab.goto" && args && args.index) {
            // Alt+9 (or a negative index) is the last tab, as Rex's action
            // resolves it; others by number.
            const i = args.index === 9 || args.index < 0 ? tabs.length - 1 : args.index - 1;
            if (tabs[i] && i !== at) parkKeyboard(Workspace.sessionId, tabs[i].window_id);
        } else if ((name === "session.next" || name === "session.previous") && sessions.length > 1) {
            parkKeyboard("", "");
        } else if (name === "session.new"
                   || (name === "client.tab.new" && !(args && args.session_id && args.session_id !== Workspace.sessionId))) {
            // A tab made in another session doesn't show, so nothing waits.
            parkKeyboard("", "");
        }
        Workspace.runAction(name, JSON.stringify(args || {}));
    }

    // A pane dragged out of the pane area can move into another tab of the
    // same session that has a tiled pane to sit next to. It joins the tiled
    // layout, beside that tab's focused pane when it's tiled.
    function tiledAnchor(windowId) {
        const win = view && view.windows ? view.windows.find(w => w.window_id === windowId) : null;
        if (!win) return "";
        const tiled = (win.layers || []).find(l => l.kind === "tiled");
        const ids = tiled ? (tiled.blocks || []).map(b => b.block_id) : [];
        if (ids.indexOf(win.focused_block_id) >= 0) return win.focused_block_id;
        return ids.length ? ids[0] : "";
    }
    // Moving the last tiled pane out of a tab that still has floating panes
    // would leave them with no layout to dock into, and Rex has no call to
    // dock into an empty one.
    function strandsFloats(blockId) {
        const win = activeTab();
        if (!win) return false;
        const tiled = (win.layers || []).find(l => l.kind === "tiled");
        const ids = tiled ? (tiled.blocks || []).map(b => b.block_id) : [];
        const floats = (win.layers || []).some(l => l.kind !== "tiled" && (l.blocks || []).length > 0);
        return floats && ids.length === 1 && ids[0] === blockId;
    }
    function activeTab() {
        return view && view.windows ? view.windows.find(w => w.window_id === view.active_window_id) : null;
    }
    property string dragSource: ""
    function acceptsDrop(sessionId, windowId) {
        return sessionId === Workspace.sessionId && !!view && !!dragSource && !strandsFloats(dragSource)
               && windowId !== view.active_window_id && tiledAnchor(windowId) !== ""
               && anchorRoomy(windowId);
    }
    // The pane a drop docks beside gets split in two across: each half
    // needs about 12 columns, as a split does. Its width comes from the
    // tab's layout (fractions of the pane area).
    function anchorRoomy(windowId) {
        const anchor = tiledAnchor(windowId);
        const win = view.windows.find(w => w.window_id === windowId);
        const tiled = win ? (win.layers || []).find(l => l.kind === "tiled") : null;
        const find = node => !node ? null : node.block_id === anchor ? node
            : node.split ? (find(node.split.before) || find(node.split.after)) : null;
        const leaf = tiled ? find(tiled.layout) : null;
        if (!leaf || !leaf.rect) return true;
        const width = leaf.rect[2] * (panes.width + Style.gap) - Style.gap;
        return width / 2 >= 12 * root.fontSize * 0.62 + 18 + Style.gap;
    }

    function openSessionPicker() {
        if (barShown) sessionPicker.openUnder(topBar.sessionAnchor);
        else commandPalette.show("sessions", "");
    }

    property Item leaderTerminal: null
    function startLeader() {
        leaderTerminal = activeFocusItem;
        leaderActive = true;
        leaderTimeout.restart();
    }
    function leaderKey(text, key, modifiers) {
        if (key === Qt.Key_Shift || key === Qt.Key_Control || key === Qt.Key_Alt || key === Qt.Key_Meta)
            return; // wait for the real key
        leaderActive = false;
        if (key === Qt.Key_Escape) return;
        if (leaderChord && Actions.chordKey(Actions.chordFor(key, modifiers)) === Actions.chordKey(leaderChord)) {
            // The leader's chord twice sends it through to the program,
            // typed by the terminal the keyboard is in.
            if (leaderTerminal && leaderTerminal.passInterceptedKey) leaderTerminal.passInterceptedKey();
            return;
        }
        const action = Actions.leaderAction(Actions.leaderKeyFor(text, key, modifiers), leaderOverrides);
        if (!action) return;
        if (action.page) commandPalette.show(action.page, "");
        else run(action.name, action.args);
    }
    Timer { id: leaderTimeout; interval: 4000; onTriggered: root.leaderActive = false }

    readonly property bool toolbarOverlay: toolbarHoverMode || toolbarHidden
    Sidebar {
        id: sidebar
        visible: root.sidebarShown
        z: root.toolbarOverlay ? 6 : 1
        // Never more than half the window, so the panes always keep room.
        width: Math.max(160, Math.min(Prefs.sidebarWidth, root.width / 2))
        height: parent.height
        x: root.layoutMode === "right" ? root.width - width : 0
        onRight: root.layoutMode === "right"
        sessions: root.sessions
        blocks: root.blocks
        currentSessionId: Workspace.sessionId
        onFocusReturned: root.refocus()
        onPaletteRequested: (page, sessionId) => {
            if (page.startsWith("settings")) settingsWindow.show(page.split(":")[1] || "");
            else commandPalette.show(page, sessionId);
        }
        onNewSessionRequested: root.run("session.new")
        onSettingsRequested: page => root.run("client.settings", { page: page })
        acceptsDrop: root.acceptsDrop
        attention: root.unseenAttention
        isUnread: root.isUnread
        statusTabVisible: st => root.statusChannelEnabled(st, "tabs")
        canNavBack: root.canNavBack
        canNavForward: root.canNavForward
        onNavBackRequested: root.navBack()
        onNavForwardRequested: root.navForward()
        Rectangle {
            visible: root.toolbarOverlay
            anchors.fill: parent
            z: -1
            color: Style.t.chrome
            border.width: 1
            border.color: Style.t.popoverBorder
        }
    }

    TopBar {
        id: topBar
        visible: root.barShown
        z: root.toolbarOverlay ? 6 : 1
        width: parent.width
        height: implicitHeight
        y: root.barAtBottom ? root.height - height : 0
        sessions: root.sessions
        view: root.view
        blocks: root.blocks
        currentSessionId: Workspace.sessionId
        sessionLabel: root.sessionLabel
        onPaletteRequested: page => commandPalette.show(page, "")
        onSessionPickerRequested: anchor => sessionPicker.openUnder(anchor)
        onShowSidebarRequested: Prefs.sidebarVisible = true
        acceptsDrop: root.acceptsDrop
        attention: root.unseenAttention
        isUnread: root.isUnread
        statusTabVisible: st => root.statusChannelEnabled(st, "tabs")
        canNavBack: root.canNavBack
        canNavForward: root.canNavForward
        onNavBackRequested: root.navBack()
        onNavForwardRequested: root.navForward()
        Rectangle {
            visible: root.toolbarOverlay
            anchors.fill: parent
            z: -1
            color: Style.t.chrome
            border.width: 1
            border.color: Style.t.popoverBorder
        }
    }

    // The gap above the panes moves the window too, as does the header of
    // each pane along the top (PaneCard.movesWindow).
    WindowDragArea {
        z: 0.5
        x: panes.x
        width: panes.width
        height: Math.max(0, panes.y)
    }

    // Thin edge trigger strip when Toolbar behavior is "Show on hover".
    Item {
        visible: root.toolbarHoverMode && !root.modalOpen
        z: 5
        readonly property bool isSide: root.vertical && Prefs.sidebarVisible
        x: isSide && root.layoutMode === "right" ? root.width - 10 : 0
        y: !isSide && root.barAtBottom ? root.height - 10 : 0
        width: isSide ? 10 : root.width
        height: isSide ? root.height : 10
        HoverHandler {
            onHoveredChanged: {
                if (hovered) {
                    toolbarHoverHide.stop();
                    root.toolbarHovered = true;
                } else {
                    toolbarHoverHide.restart();
                }
            }
        }
    }

    PaneArea {
        id: panes
        onFocusedBlockIdChanged: Qt.callLater(root.recordNavFocus)
        // Only while the pane it was approved for is still there.
        confirmPaste: (text, go, blockId, reason) => pasteConfirm.ask(text, key => {
            // The held key's repeats go nowhere, pasted or not.
            if (key) clipboardProbe.swallowHeldKey(key, 0);
            if (panes.cardFor(blockId)) go(key);
        }, reason)
        refusePaste: message => linkNotice.failure(message, "Too big to paste")
        readonly property real sideInset: root.sidebarTakesSpace ? sidebar.width : Style.gap
        x: root.sidebarTakesSpace && root.layoutMode === "left" ? sidebar.width : Style.gap
        y: root.barTakesSpace && !root.barAtBottom ? topBar.height : Style.gap
        width: root.width - sideInset - Style.gap
        height: root.height - (root.barTakesSpace ? topBar.height : Style.gap) - Style.gap
        // Pane corners in the window's rounded corners share their center:
        // the window's radius less the gap between them.
        windowEdges: (root.sidebarTakesSpace && root.layoutMode === "left" ? 0 : 1)
                   | (root.barTakesSpace && !root.barAtBottom ? 0 : 2)
                   | (root.sidebarTakesSpace && root.layoutMode === "right" ? 0 : 4)
                   | (root.barTakesSpace && root.barAtBottom ? 0 : 8)
        windowCornerRadius: root.roundedCorners ? Math.max(0, Style.windowRadius - Style.gap) : Style.radius
        view: root.view
        blocks: root.blocks
        fontSize: root.fontSize
        leaderActive: root.leaderActive
        inputBlocked: root.modalOpen
        inputHeld: root.switchPending
        holdFocus: restoreHold.running
        // Nor its buttons, dividers or drags: they'd act on the tab leaving.
        enabled: !root.overlayOpen && !root.switchPending
        onLeaderKey: (text, key, modifiers) => root.leaderKey(text, key, modifiers)

        // Dragging a pane over the sidebar or tab strip targets that tab.
        onPaneDragMoved: (blockId, p) => {
            root.dragSource = blockId;
            sidebar.dragPoint = sidebar.visible ? mapToItem(sidebar, p.x, p.y) : Qt.point(-1, -1);
            topBar.dragPoint = topBar.visible ? mapToItem(topBar, p.x, p.y) : Qt.point(-1, -1);
        }
        onPaneDroppedOutside: (blockId, p) => {
            // Hit-test again at the release point, so the tab under the
            // pointer now is the one it lands in.
            sidebar.dragPoint = sidebar.visible ? mapToItem(sidebar, p.x, p.y) : Qt.point(-1, -1);
            topBar.dragPoint = topBar.visible ? mapToItem(topBar, p.x, p.y) : Qt.point(-1, -1);
            const target = sidebar.dropTarget || topBar.dropTarget;
            if (!target || !root.acceptsDrop(target.session_id, target.window_id)) return;
            Workspace.call("session.move_block", JSON.stringify({ session_id: Workspace.sessionId, block_id: blockId,
                anchor_block_id: root.tiledAnchor(target.window_id), direction: "horizontal", side: "after" }));
            Nav.focusWindow(Workspace.sessionId, target.window_id);
        }
        onPaneDragEnded: {
            root.dragSource = "";
            sidebar.dragPoint = Qt.point(-1, -1);
            topBar.dragPoint = Qt.point(-1, -1);
            sidebar.dropTarget = null;
            topBar.dropTarget = null;
        }
    }

    // While the server is away (restarting, or the network dropped), the
    // last screen stays up and a quiet capsule says we're on it.
    Rectangle {
        id: reconnecting
        readonly property bool shown: Workspace.status === "reconnecting" && !!root.view
        anchors.horizontalCenter: panes.horizontalCenter
        y: panes.y + 10
        z: 5
        // Never wider than the panes it sits on; a long host name elides.
        width: Math.min(reconnectRow.implicitWidth + 24, panes.width - 24)
        clip: true
        height: 26
        radius: Style.capsule(26)
        color: Style.t.container
        border.width: 1
        border.color: Style.t.popoverBorder
        opacity: shown ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: Style.ms(160) } }
        Row {
            id: reconnectRow
            anchors.centerIn: parent
            spacing: 7
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: "refresh-cw"
                size: 13
                color: Style.t.textSecondary
                RotationAnimation on rotation { from: 0; to: 360; duration: 1400; loops: Animation.Infinite; running: reconnecting.shown }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, Math.min(implicitWidth, panes.width - 24 - 24 - 20))
                elide: Text.ElideRight
                text: "Reconnecting to " + (Workspace.hostKey === "local" ? "the server" : Workspace.hostLabel) + "…"
                textFormat: Text.PlainText
                color: Style.t.textSecondary
                font.family: Style.uiFont
                font.pixelSize: 12
                renderType: Text.NativeRendering
            }
        }
        MouseArea { anchors.fill: parent; onClicked: Workspace.retryHost(Workspace.hostKey) }
    }

    Item {
        id: emptyState
        anchors.fill: panes
        visible: !root.view

        readonly property bool isConnecting: Workspace.status === "connecting" || !Workspace.status
        readonly property bool isMissingServer: Workspace.status === "missing_server"
        // Snap only: the snap can't open the server's socket, so a host-side
        // bridge (snap/local/rex-host-bridge) forwards one into its runtime dir.
        readonly property bool isMissingBridge: Workspace.status === "missing_bridge"
        // Superlogical's Linux install steps: the script adds their apt (or dnf,
        // pacman...) repository, and `rex server install` keeps a personal
        // server running. Don't suggest `apt install rex`: Ubuntu's archive has
        // an unrelated package by that name.
        readonly property string installCommands: "curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh\nrex server install"
        readonly property string setupCommands: isMissingBridge
            ? "# If Rex isn’t installed yet:\n" + installCommands
              + "\n# Then let the snap reach it:\nsh /snap/rex-community/current/bin/rex-host-bridge"
            : installCommands
        readonly property string errorDetail: {
            const raw = Workspace.status || "";
            return raw.replace(/^error:\s*/, "").replace(/^(io|protocol|websocket):\s*/, "");
        }

        Column {
            anchors.centerIn: parent
            width: Math.min(460, Math.max(0, parent.width - 48))
            spacing: 14

            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 56
                height: 56
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
                sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
                source: Qt.resolvedUrl("../../packaging/icons/rex-community.png")
            }

            // Quiet connecting state.
            Text {
                visible: emptyState.isConnecting
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: "Reaching for the server…"
                textFormat: Text.PlainText
                color: Style.t.textSecondary
                font.family: Style.uiFont
                font.pixelSize: 15
                renderType: Text.NativeRendering
            }

            // Missing local Rex server or offline connection error.
            Column {
                visible: !emptyState.isConnecting
                width: parent.width
                spacing: 12

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: emptyState.isMissingBridge ? "Connect the snap to your Rex server"
                        : emptyState.isMissingServer ? "Rex server isn’t installed" : "Couldn’t reach the Rex server"
                    textFormat: Text.PlainText
                    color: Style.t.text
                    font.family: Style.uiFont
                    font.pixelSize: 17
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: emptyState.isMissingBridge
                        ? "The snap is sandboxed, so it can’t reach your Rex server’s socket or start the server itself. Run these in a normal terminal (outside the snap), then retry. The last command adds a small systemd user socket that forwards to the server."
                        : emptyState.isMissingServer
                        ? "Rex Community Client is a client only and needs a Rex server to run and keep your terminal sessions. Install it with Superlogical’s script and keep a personal server running, then retry."
                        : (emptyState.errorDetail || "Check that the Rex server is running and try again.")
                    textFormat: Text.PlainText
                    color: Style.t.textSecondary
                    font.family: Style.uiFont
                    font.pixelSize: 13
                    lineHeight: 1.35
                    renderType: Text.NativeRendering
                }

                Rectangle {
                    visible: emptyState.isMissingServer || emptyState.isMissingBridge
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, setupText.implicitWidth + 24)
                    height: setupText.implicitHeight + 16
                    radius: Style.radius
                    color: Style.t.field
                    TextEdit {
                        id: setupText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, parent.parent.width - 24)
                        text: Actions.highlightShell(emptyState.setupCommands, {
                            comment: Style.t.codeComment, command: Style.t.codeCommand, flag: Style.t.codeFlag,
                            string: Style.t.codeString, operator: Style.t.codeOperator
                        })
                        textFormat: TextEdit.RichText
                        wrapMode: TextEdit.Wrap
                        readOnly: true
                        selectByMouse: true
                        color: Style.t.text
                        font.family: Style.monoFont
                        font.pixelSize: 12
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 8

                    SettingButton {
                        visible: emptyState.isMissingServer || emptyState.isMissingBridge
                        text: "Copy Commands"
                        icon: "copy"
                        primary: true
                        onClicked: clipboardProbe.copyText(emptyState.setupCommands)
                    }
                    SettingButton {
                        visible: emptyState.isMissingServer || emptyState.isMissingBridge
                        text: "Install Guide"
                        icon: "external-link"
                        onClicked: Qt.openUrlExternally(Remote.rexInstallUrl)
                    }
                    SettingButton {
                        text: "Retry"
                        icon: "refresh-cw"
                        primary: !emptyState.isMissingServer && !emptyState.isMissingBridge
                        onClicked: Workspace.retryHost(Workspace.hostKey || "local")
                    }
                    SettingButton {
                        text: "Server Settings"
                        icon: "server"
                        onClicked: settingsWindow.show("server")
                    }
                }

                Text {
                    visible: emptyState.isMissingServer || emptyState.isMissingBridge
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "Connecting to a remote server instead? Launch with REX_SERVER=<address>."
                    textFormat: Text.PlainText
                    color: Style.t.textTertiary
                    font.family: Style.uiFont
                    font.pixelSize: 11
                    renderType: Text.NativeRendering
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "Unofficial Linux client for Rex, until Superlogical ships an official one. Not affiliated with or endorsed by Superlogical; client only, no Rex server bundled."
                textFormat: Text.PlainText
                color: Style.t.textTertiary
                font.family: Style.uiFont
                font.pixelSize: 11
                lineHeight: 1.3
                renderType: Text.NativeRendering
            }
        }
    }

    PasteConfirm { id: pasteConfirm; anchors.fill: parent; z: 11; onClosed: root.refocus() }

    LinkNotice {
        id: linkNotice
        readonly property string pos: Prefs.notificationPosition || "bottom-right"
        maxWidth: panes.width - 32
        x: pos.indexOf("left") >= 0 ? panes.x + 14
         : pos.indexOf("right") >= 0 ? panes.x + panes.width - width - 14
         : panes.x + (panes.width - width) / 2
        y: pos.indexOf("top") >= 0 ? panes.y + 14 : panes.y + panes.height - height - 14
        z: 5
    }

    // Confirmation overlay for non-web links (ssh://, etc.) when "Links that open apps" is Ask First.
    function openPendingExternalLink(trust) {
        const u = root.pendingExternalLink;
        if (!u) return;
        if (trust) root.trustScheme(root.pendingExternalScheme);
        root.pendingExternalLink = "";
        root.pendingExternalScheme = "";
        root.refocus();
        if (!Qt.openUrlExternally(u)) linkNotice.failure("Couldn't open " + u);
    }
    function cancelPendingExternalLink() {
        if (!root.pendingExternalLink) return;
        root.pendingExternalLink = "";
        root.pendingExternalScheme = "";
        root.refocus();
    }
    Item {
        id: linkConfirmOverlay
        anchors.fill: parent
        z: 13
        visible: root.pendingExternalLink !== ""
        onVisibleChanged: if (visible) linkConfirmCard.forceActiveFocus()
        Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.42) }
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.cancelPendingExternalLink() }
        Rectangle {
            id: linkConfirmCard
            width: Math.min(440, parent.width - 48)
            height: linkCol.implicitHeight + 32
            anchors.centerIn: parent
            radius: Style.r(12)
            color: Style.t.container
            border.width: 1
            border.color: Style.t.popoverBorder
            focus: linkConfirmOverlay.visible
            Keys.onEscapePressed: event => { event.accepted = true; if (!event.isAutoRepeat) root.cancelPendingExternalLink(); }
            Keys.onReturnPressed: event => {
                event.accepted = true;
                if (!event.isAutoRepeat && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier)
                    root.openPendingExternalLink(false);
            }
            Keys.onEnterPressed: event => {
                event.accepted = true;
                if (!event.isAutoRepeat && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier)
                    root.openPendingExternalLink(false);
            }
            Keys.onPressed: event => event.accepted = true
            Column {
                id: linkCol
                x: 18; y: 16; width: parent.width - 36; spacing: 12
                Text {
                    text: "Open " + root.pendingExternalScheme + ":// link?"
                    color: Style.t.text; font.family: Style.uiFont; font.pixelSize: 15; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width; wrapMode: Text.WrapAnywhere
                    text: root.pendingExternalLink
                    color: Style.t.textSecondary; font.family: Style.monoFont; font.pixelSize: 12
                }
                Row {
                    anchors.right: parent.right; spacing: 8
                    SettingButton { text: "Cancel"; onClicked: root.cancelPendingExternalLink() }
                    SettingButton {
                        text: "Always Open"
                        onClicked: root.openPendingExternalLink(true)
                    }
                    SettingButton {
                        text: "Open"
                        primary: true
                        onClicked: root.openPendingExternalLink(false)
                    }
                }
            }
        }
    }

    LeaderHint {
        // Centred on the panes, but never past the window's edges.
        maxWidth: root.width - 24
        x: Math.max(12, Math.min(root.width - width - 12, panes.x + panes.width / 2 - width / 2))
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 32
        shown: root.leaderActive && Prefs.showsKeySequenceHints
        chord: root.leaderChord
        overrides: root.leaderOverrides
    }

    CommandPalette {
        id: commandPalette
        anchors.fill: parent
        z: 10
        sessions: root.sessions
        blocks: root.blocks
        currentSessionId: Workspace.sessionId
        onRunAction: name => root.run(name)
        onClosed: root.refocus()
    }

    SettingsWindow {
        id: settingsWindow
        anchors.fill: parent
        z: 12
        onClosed: root.refocus()
    }

    SessionPicker {
        id: sessionPicker
        sessions: root.sessions
        currentSessionId: Workspace.sessionId
        onClosed: root.refocus()
    }

    HostSheet {
        id: hostSheet
        anchors.fill: parent
        // Above Settings, which opens it from the Remote Hosts page.
        z: 13
        onClosed: root.refocus()
    }

    // Shown when `rex-community -e <cmd>` fails to start so a graphical launch
    // makes the error visible instead of dropping keyboard focus into an
    // unrelated existing shell.
    Item {
        id: launchErrorOverlay
        anchors.fill: parent
        z: 14
        visible: root.launchErrorOpen
        onVisibleChanged: if (visible) launchErrorCard.forceActiveFocus()
        Component.onCompleted: if (visible) launchErrorCard.forceActiveFocus()

        Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.45) }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onWheel: wheel => wheel.accepted = true
        }
        Rectangle {
            id: launchErrorCard
            width: Math.min(440, parent.width - 24)
            height: Math.min(launchErrorCol.implicitHeight + 32, parent.height - 24)
            x: (parent.width - width) / 2
            y: Math.max(12, (parent.height - height) / 3)
            radius: Style.r(14)
            color: Style.t.container
            border.width: 1
            border.color: Style.t.popoverBorder
            clip: true

            Keys.onEscapePressed: event => { if (!event.isAutoRepeat) Qt.exit(1); }
            Keys.onReturnPressed: event => {
                if (!event.isAutoRepeat && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier) Qt.exit(1);
            }
            Keys.onEnterPressed: event => {
                if (!event.isAutoRepeat && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier) Qt.exit(1);
            }
            Keys.onPressed: event => event.accepted = true

            Column {
                id: launchErrorCol
                x: 16
                y: 16
                width: parent.width - 32
                spacing: 12
                Text {
                    width: parent.width
                    text: "Couldn’t launch command"
                    color: Style.t.text
                    font.family: Style.uiFont
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                    renderType: Text.NativeRendering
                }
                Text {
                    width: parent.width
                    text: Workspace.launchError
                    textFormat: Text.PlainText
                    color: Style.t.textSecondary
                    font.family: Style.uiFont
                    font.pixelSize: 12
                    wrapMode: Text.Wrap
                    maximumLineCount: 6
                    elide: Text.ElideRight
                    renderType: Text.NativeRendering
                }
                Row {
                    anchors.right: parent.right
                    spacing: 8
                    Rectangle {
                        visible: !!root.view
                        width: openWsLabel.implicitWidth + 28
                        height: 30
                        radius: Style.capsule(30)
                        color: openWsMouse.containsMouse ? Style.t.containerActive : Style.t.field
                        Text {
                            id: openWsLabel
                            anchors.centerIn: parent
                            text: "Open Workspace"
                            color: Style.t.text
                            font.family: Style.uiFont
                            font.pixelSize: 13
                            renderType: Text.NativeRendering
                        }
                        MouseArea {
                            id: openWsMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Workspace.clearLaunchError(); root.refocus(); }
                        }
                    }
                    Rectangle {
                        width: closeErrLabel.implicitWidth + 28
                        height: 30
                        radius: Style.capsule(30)
                        color: Style.t.accent
                        Text {
                            id: closeErrLabel
                            anchors.centerIn: parent
                            text: "Close"
                            color: Style.t.onAccent
                            font.family: Style.uiFont
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            renderType: Text.NativeRendering
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Qt.exit(1)
                        }
                    }
                }
            }
        }
    }

    // For testing without a display: --screenshot=PATH saves the window to
    // PATH a few seconds after start, then quits. With --screenshot-delay=MS
    // to wait longer.
    Timer {
        readonly property var ownArgs: {
            const out = [];
            for (const a of Qt.application.arguments) {
                if (a === "-e") break;
                out.push(a);
            }
            return out;
        }
        readonly property string path: {
            const a = ownArgs.find(x => x.startsWith("--screenshot="));
            return a ? a.slice("--screenshot=".length) : "";
        }
        readonly property int delay: {
            const a = ownArgs.find(x => x.startsWith("--screenshot-delay="));
            return a ? parseInt(a.slice("--screenshot-delay=".length)) : 4000;
        }
        running: path !== ""
        interval: delay
        onTriggered: {
            const ok = root.contentItem.grabToImage(result => {
                const saved = result.saveToFile(path);
                console.log("rex-community: screenshot " + (saved ? "saved to " : "couldn't be saved to ") + path);
                Qt.exit(saved ? 0 : 1);
            });
            if (!ok) {
                console.log("rex-community: couldn't grab the window for a screenshot");
                Qt.exit(1);
            }
        }
    }

    // App shortcuts: Rex's defaults with Ctrl+Shift where Rex uses Cmd, the
    // Ghostty-style splits, tmux-style Alt and Ctrl+Alt bindings, and
    // Ctrl+Space as the leader. A binding in init.lua will replace these once
    // the client reads its keymap from the server.
    // Off while the leader waits, so a second press of its chord reaches
    // leaderKey, which sends it through to the program.
    // Only in a terminal: the leader's next key has to reach one.
    Shortcut { sequences: root.sequencesFor("client.leader", ["Ctrl+Space"]); autoRepeat: false; enabled: sequences.length > 0 && !root.modalOpen && !root.leaderActive && root.terminalFocused
               onActivated: root.startLeader() }
    // The host sheet, paste prompt, and launch error sit above both; they keep
    // the keyboard until dismissed. ApplicationShortcut lets workspace chords
    // work while non-modal popups like ActivityPopover are open.
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.palette.toggle", ["Ctrl+Shift+P"]); enabled: sequences.length > 0 && !hostSheet.open && !pasteConfirm.open && !root.launchErrorOpen && root.pendingExternalLink === "" && !root.leaderActive && !(settingsWindow.open && Nav.recordingShortcut) && Nav.openMenus === 0; onActivated: root.run("client.palette.toggle") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.settings", ["Ctrl+,"]); enabled: sequences.length > 0 && !hostSheet.open && !pasteConfirm.open && !root.launchErrorOpen && root.pendingExternalLink === "" && !root.leaderActive && !(settingsWindow.open && Nav.recordingShortcut) && Nav.openMenus === 0; onActivated: root.run("client.settings") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.window.fullscreen.toggle", ["F11"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.window.fullscreen.toggle") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("session.switch", ["Ctrl+Shift+K"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("session.switch") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("session.new", ["Ctrl+Shift+N"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("session.new") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("session.next", ["Alt+Shift+]", "Alt+}"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("session.next") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("session.previous", ["Alt+Shift+[", "Alt+{"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("session.previous") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("session.refresh", ["Ctrl+Shift+R"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("session.refresh") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.tab.new", ["Ctrl+Shift+T"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.new") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.tab.close", ["Ctrl+Alt+W"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.close") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.tab.move.backward", ["Ctrl+Shift+PgUp"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.move.backward") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.tab.move.forward", ["Ctrl+Shift+PgDown"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.move.forward") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.close", ["Ctrl+Shift+W"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.close") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.split.right", ["Ctrl+Shift+D", "Ctrl+Shift+Right", "Ctrl+Shift+O", "Alt+Shift+Return"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.split.right") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.split.down", ["Ctrl+Shift+E", "Ctrl+Shift+Down", "Alt+Return"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.split.down") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.split.left", ["Ctrl+Shift+Left"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.split.left") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.split.up", ["Ctrl+Shift+Up"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.split.up") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.split.auto", ["Ctrl+Alt+D"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.split.auto") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.zoom", ["Ctrl+Shift+Return"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.zoom") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.balance", ["Ctrl+Alt+="]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.balance") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.undo_close", ["Ctrl+Shift+Z"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.undo_close") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.sidebar.activity.toggle", ["Ctrl+."]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.sidebar.activity.toggle") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.sidebar.filter.focus", ["Ctrl+Alt+F"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.sidebar.filter.focus") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.toolbar.reveal", ["Ctrl+Alt+T"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.toolbar.reveal") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.float", ["Ctrl+Alt+Return"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.float") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.new_floating", ["Ctrl+Alt+N"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.new_floating") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.minimize_floating", ["Ctrl+Alt+M"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.minimize_floating") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.minimize_all_floating", ["Ctrl+Alt+Shift+Return"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.minimize_all_floating") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.move.left", ["Ctrl+Alt+Shift+Left"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.move.left") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.move.right", ["Ctrl+Alt+Shift+Right"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.move.right") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.move.up", ["Ctrl+Alt+Shift+Up"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.move.up") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.move.down", ["Ctrl+Alt+Shift+Down"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.move.down") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.tab_style.toggle", ["Ctrl+Shift+S"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab_style.toggle") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.sidebar.toggle", ["Ctrl+?", "Ctrl+Shift+/"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.sidebar.toggle") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.tab.next", ["Ctrl+Tab", "Ctrl+PgDown", "Ctrl+Shift+]", "Ctrl+}"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.next") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.tab.previous", ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab", "Ctrl+PgUp", "Ctrl+Shift+[", "Ctrl+{"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.tab.previous") }
    // Alt+Left and Alt+Right stay with the terminal (word moves in shells
    // and editors), as in Rex; tabs move with Ctrl+Tab and Ctrl+Shift+Tab.
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus.left", ["Ctrl+Alt+Left"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus.left") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus.right", ["Ctrl+Alt+Right"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus.right") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus.up", ["Ctrl+Alt+Up"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus.up") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus.down", ["Ctrl+Alt+Down"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus.down") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus_next", ["Alt+]"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus_next") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("pane.focus_previous", ["Alt+["]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.focus_previous") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.navigate.back", ["Ctrl+Alt+["]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.navigate.back") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.navigate.forward", ["Ctrl+Alt+]"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.navigate.forward") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.font.increase", ["Ctrl+=", "Ctrl++"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.font.increase") }
    Shortcut { context: Qt.ApplicationShortcut; sequences: root.sequencesFor("client.font.decrease", ["Ctrl+-"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.font.decrease") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("client.font.reset", ["Ctrl+0"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("client.font.reset") }
    Shortcut { context: Qt.ApplicationShortcut; autoRepeat: false; sequences: root.sequencesFor("pane.copy", ["Ctrl+Shift+C"]); enabled: sequences.length > 0 && !root.shortcutsOff; onActivated: root.run("pane.copy") }
    Shortcut { autoRepeat: false; sequences: root.sequencesFor("pane.paste", ["Ctrl+Shift+V"]); enabled: sequences.length > 0 && !root.shortcutsOff && root.terminalFocused; onActivated: root.run("pane.paste") }
    Shortcut { sequences: root.sequencesFor("client.scroll.page_up", ["Shift+PgUp"]); enabled: sequences.length > 0 && !root.shortcutsOff && root.terminalFocused && !root.activeTerminalAltScreen; onActivated: root.run("client.scroll.page_up") }
    Shortcut { sequences: root.sequencesFor("client.scroll.page_down", ["Shift+PgDown"]); enabled: sequences.length > 0 && !root.shortcutsOff && root.terminalFocused && !root.activeTerminalAltScreen; onActivated: root.run("client.scroll.page_down") }
    // Shift+Insert pastes the primary selection, as in Ghostty on Linux
    // (and X terminals before it); Ctrl+Shift+V pastes the clipboard.
    Shortcut {
        sequence: "Shift+Insert"
        autoRepeat: false
        enabled: !root.shortcutsOff && root.terminalFocused && !root.chordClaimed("Shift+Insert")
        onActivated: {
            const block = root.keyboardBlockId;
            const text = clipboardProbe.primaryText();
            if (block && text) panes.paste(block, text, true);
        }
    }
    Repeater {
        model: 9
        delegate: Item {
            required property int index
            Shortcut { context: Qt.ApplicationShortcut; sequence: "Alt+" + (index + 1); enabled: !root.shortcutsOff && !root.chordClaimed(sequence); onActivated: root.run("client.tab.goto", { index: index + 1 }) }
            Shortcut {
                context: Qt.ApplicationShortcut
                sequence: "Alt+Shift+" + (index + 1)
                autoRepeat: false
                enabled: !root.shortcutsOff && !root.chordClaimed(sequence)
                onActivated: if (index < root.sessions.length) Nav.switchSession(root.sessions[index].session_id)
            }
        }
    }

    // Custom shortcuts recorded in Settings > Shortcuts for actions without a built-in Shortcut above.
    Repeater {
        model: Object.keys(root.shortcutOverrides).filter(k => !!root.shortcutOverrides[k] && !root.builtinShortcutActions[k])
        delegate: Item {
            required property string modelData
            Shortcut {
                context: Qt.ApplicationShortcut
                autoRepeat: false
                sequences: Actions.expandShortcut(root.shortcutOverrides[modelData] || "")
                enabled: !root.shortcutsOff && sequences.length > 0
                onActivated: {
                    const entry = Actions.list.find(a => a.name === modelData);
                    if (entry && entry.page) commandPalette.show(entry.page, "");
                    else root.run(modelData);
                }
            }
        }
    }

    // Clipboard access lives on TerminalItem; an invisible one serves the window.
    TerminalItem { id: clipboardProbe; visible: false; width: 0; height: 0 }

    WindowResizeEdges { anchors.fill: parent; z: 50 }

    // Holds everything else in the window so its layer can round the
    // corners (a layer on the window's contentItem itself renders nothing).
    // The other top-level items move in once created; they keep their
    // geometry and stacking order, since windowFrame fills the window.
    Item {
        id: windowFrame
        anchors.fill: parent
        // GraphicsInfo only attaches to items: on the Window it reads undefined.
        readonly property int graphicsApi: GraphicsInfo.api
        // The layer's effect item lands in contentItem, so it must only
        // exist after the move below, or the effect would mask itself.
        property bool framed: false
        layer.enabled: framed && root.roundedCorners
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: windowMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
        Rectangle {
            anchors.fill: parent
            z: -1
            visible: root.roundedCorners
            color: Style.chromeBackground
        }
        Component.onCompleted: {
            for (const child of Array.from(root.contentItem.children)) {
                if (child !== windowFrame && child !== windowMask && child !== windowOutline)
                    child.parent = windowFrame;
            }
            framed = true;
        }
    }
    Item {
        id: windowMask
        anchors.fill: parent
        visible: false
        layer.enabled: root.roundedCorners
        Rectangle {
            anchors.fill: parent
            radius: Style.windowRadius
            antialiasing: true
        }
    }
    // libadwaita's faint inner outline, which keeps the edge readable
    // against a background of the same color.
    Rectangle {
        id: windowOutline
        anchors.fill: parent
        z: 1000
        visible: root.roundedCorners
        color: "transparent"
        radius: Style.windowRadius
        antialiasing: true
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.07)
    }
}
