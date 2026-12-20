//@ pragma UseQApplication
//@ pragma IconTheme Adwaita
import QtQuick
import QtQuick.Effects
import Qt.labs.folderlistmodel
import QtQuick.Dialogs
import QtCore
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets
import "calculator.js" as Calculator
import "layout.js" as Layout
import "marks.js" as Marks

ShellRoot {
    id: glass
    // Keep the bar and its anchored menus on the same output. Keyboard overlays follow focus.
    readonly property var mainOutput: Quickshell.screens[0] ?? null
    readonly property var activeOutput: Hyprland.focusedMonitor?.screen || mainOutput
    readonly property int chromeFont: Layout.wide(mainOutput) ? 14 : 13
    // Animation is visual only: surface visibility, hit-testing and focus remain immediate.
    WindowSwitcher { output: glass.activeOutput; accent: glass.accent; onOpening: glass.overlay = "" }
    property var trayMenuOnlyIds: []
    property var trayNameHints: ({})
    function trayText(value) {
      return String(value || "").replace(/[\u0000-\u0020\u007f-\u009f\u202a-\u202e\u2066-\u2069]+/g," ").trim().slice(0,120)
    }
    function trayKey(value) {
      return trayText(value).replace(/\.desktop$/i,"").toLowerCase()
    }
    function trayReadable(value, itemId) {
      const t=trayText(value)
      if (!t || /^[:/]/.test(t) || /^(?:https?|file):/i.test(t)) return ""
      if (/^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+){2,}$/.test(t) ||
          /^[A-Za-z0-9_-]+_[A-Za-z0-9_-]+$/.test(t) ||
          /^\d+$/.test(t)) return ""
      if (t===itemId && /^[A-Za-z0-9_-]+$/.test(t)) return ""
      return t
    }
    function trayAppName(item) {
      if (!item) return "Меню приложения"
      const title=trayText(item.title), tip=trayText(item.tooltipTitle), itemId=trayText(item.id)
      const hints=Object.prototype.hasOwnProperty.call(trayNameHints,itemId) && Array.isArray(trayNameHints[itemId]) ? trayNameHints[itemId] : []
      const apps=DesktopEntries.applications.values
      for (const raw of [title,...hints,itemId,tip]) {
        const key=trayKey(raw)
        if (!key) continue
        const direct=DesktopEntries.byId(raw.replace(/\.desktop$/i,""))
        if (direct?.name) return trayText(direct.name)
        const matches=apps.filter(app=>trayKey(app.id)===key || trayKey(app.startupClass)===key)
        if (matches.length===1 && matches[0].name) return trayText(matches[0].name)
      }
      return trayReadable(title,itemId) || trayReadable(tip,itemId) || "Меню приложения"
    }
    Timer { id: trayRefresh; interval: 380; running: true; onTriggered: if (!trayCapabilities.running) trayCapabilities.running = true }
    Process {
      id: trayCapabilities
      command: ["vesper-tray-menus", "--metadata"]
      stdout: StdioCollector { onStreamFinished: {
        try {
          const info=JSON.parse(text)
          if (Array.isArray(info.menuOnly)) glass.trayMenuOnlyIds=info.menuOnly
          if (info.hints && typeof info.hints==="object") glass.trayNameHints=info.hints
        } catch(e) {}
      } }
    }
    property string overlay: ""
    property bool focusMode: false
    readonly property var btAdapter: Bluetooth.defaultAdapter
    property bool wifiActionBusy: false
    property bool wallpaperApplying: false
    property bool airplaneMode: false
    property bool airplaneBusy: false
    property string radioError: ""
    readonly property string radioCommand: "vesper-radios"
    Process {
      id: airplaneRead
      command: [glass.radioCommand,"status"]
      running: true
      stdout: StdioCollector { onStreamFinished: glass.airplaneMode = text.trim() === "on" }
    }
    Process {
      id: airplaneToggle
      command: [glass.radioCommand,"toggle"]
      stdout: StdioCollector { onStreamFinished: {
        const value=text.trim();
        if (value === "on" || value === "off") glass.airplaneMode = value === "on";
      } }
      onExited: (code, _status) => {
        glass.airplaneBusy=false;
        if (code !== 0) glass.radioError="Не удалось переключить режим полёта";
      }
    }
    property var noticeHistory: []
    property bool optics: false
    Process {
      command: ["hyprctl", "plugin", "list"]
      running: true
      stdout: StdioCollector { onStreamFinished: glass.optics = text.includes("Plugin hyprglass ") }
    }
    property var desktopPrefs: ({dock:"auto",motion:"full",gestures:"on",scroll:"natural",windows:"tiled",terminal:"Return",close:"Q",search:"space"})
    property string osName: "Linux"
    property string osPrettyName: "Linux"
    readonly property bool pinDock: desktopPrefs.dock==="always"
    property bool settingsOpen: false
    property int settingsPage: 0
    property string settingsError: ""
    property bool settingsLoading: true
    readonly property bool settingsBusy: prefsAction.running || prefsReload.running || settingsLoading
    function motionDuration(ms) { return desktopPrefs.motion==="reduced" ? 0 : ms; }
    function editPreferences(argv) {
      if (settingsBusy) return;
      settingsError = "";
      prefsAction.command = [Quickshell.shellPath("settings-backend"),...argv];
      prefsAction.running = true;
    }
    function flipDock() {
      const current = desktopPrefs.dock;
      editPreferences(["set","dock",current==="always" ? "auto" : "always"]);
    }
    function showSettings(page) {
      overlay = "";
      settingsPage = Math.max(0,Math.min(5,page || 0));
      settingsOpen = true;
      Qt.callLater(() => {
        const w = ToplevelManager.toplevels.values.find(t => t.title === "Настройки Vesper");
        if (settingsOpen && w) w.activate();
      });
    }
    function settingsOpenSection(name) {
      settingsOpen = false;
      if (name==="wallpaper") openWallpaperPicker();
      else overlay = name;
    }
    function settingsPower(action) {
      settingsOpen = false;
      if (action==="lock") { go(["vesper-lock"]); return; }
      if (!["suspend","reboot","poweroff"].includes(action)) return;
      bar.anchorX = 9;
      overlay = "system";
      powerAction = action;
    }
    Process {
      id: prefsAction
      command: [Quickshell.shellPath("settings-backend"),"get"]
      running: true
      stdout: StdioCollector { id:prefsReply }
      onExited: (code,_status) => {
        glass.settingsLoading = false;
        try {
          const result = JSON.parse(prefsReply.text);
          if (result.system?.name) {
            glass.osName = result.system.name;
            glass.osPrettyName = result.system.pretty || result.system.name;
          }
          if (!result.ok || code !== 0) { glass.settingsError = result.error || "Не удалось сохранить настройки"; return; }
          const reload = command[1]==="reset" || command[1]==="set" && command[2]!=="dock";
          glass.desktopPrefs = result.values;
          if (reload) prefsReload.running = true;
        } catch (_) { glass.settingsError = "Не удалось прочитать настройки Vesper"; }
      }
    }
    Process {
      id:prefsReload
      command: ["hyprctl","reload"]
      onExited: (code,_status) => { if (code !== 0) glass.settingsError="Настройки сохранены, но Hyprland не применил их"; }
    }
    LazyLoader {
      id: settingsLoader
      active: glass.settingsOpen
      SettingsWindow {
        accent:glass.accent; typeface:glass.typeface
        values:glass.desktopPrefs; saving:glass.settingsBusy; saveError:glass.settingsError
        battery:glass.battery; charging:glass.charging; osName:glass.osName; osPrettyName:glass.osPrettyName
        page:glass.settingsPage
        onPageRequested:page=>glass.settingsPage=page
        onDismissed:glass.settingsOpen=false
        onChange:(key,value)=>glass.editPreferences(["set",key,value])
        onResetPreferences:glass.editPreferences(["reset"])
        onOpenSection:name=>glass.settingsOpenSection(name)
        onPower:action=>glass.settingsPower(action)
      }
    }
    property string wallpaperMode: wallSource.text().trim()
    readonly property bool deskEmpty: !(Hyprland.focusedWorkspace?.toplevels.values.some(w => !!w) ?? false)
    property string keyboard: "EN"
    readonly property var powerDisplay: UPower.displayDevice
    readonly property bool powerReady: !!powerDisplay?.ready && !!powerDisplay?.isPresent
    property int batteryFallback: -1
    property bool chargingFallback: false
    readonly property int battery: powerReady ? Math.max(0, Math.min(100, Math.round(powerDisplay.percentage * 100))) : batteryFallback
    readonly property bool charging: powerReady ? powerDisplay.state === UPowerDeviceState.Charging : chargingFallback
    property int light: -1
    property string powerAction: ""
    readonly property var media: Mpris.players.values.find(p => p.playbackState === MprisPlaybackState.Playing) || Mpris.players.values[0] || null
    readonly property color ink: "#f7f7fa"
    readonly property color muted: "#c7c7cf"
    property color accent: "#bbc2ce"
    property string accentHex: "#bbc2ce"
    property string accentSamplePath: ""
    readonly property string accentWallpaper: wallpaperMode
    readonly property color accentSolid: Qt.rgba(.095+.42*accent.r, .10+.42*accent.g, .12+.42*accent.b, 1)
    function accentTint(alpha) { return Qt.rgba(accent.r,accent.g,accent.b,alpha); }
    Behavior on accent { ColorAnimation { duration:glass.motionDuration(190); easing.type:Easing.OutCubic } }
    onAccentWallpaperChanged: Qt.callLater(glass.queueAccent)
    Component.onCompleted: Qt.callLater(glass.queueAccent)
    function queueAccent() {
      if (!accentRead.running) accentDelay.restart();
    }
    Timer {
      id:accentDelay
      interval:135
      onTriggered: {
        if (accentRead.running) return;
        glass.accentSamplePath=glass.accentWallpaper;
        accentRead.command=[Quickshell.shellPath("wallpaper-accent"),"--apply","--",glass.accentSamplePath];
        accentRead.running=true;
      }
    }
    Process {
      id:accentRead
      stdout:StdioCollector {
        onStreamFinished: {
          if (glass.accentSamplePath!==glass.accentWallpaper) return;
          try {
            const value=JSON.parse(text).color;
            if (!/^#[a-f0-9]{6}$/.test(value)) return;
            glass.accentHex=value;
            glass.accent=value;
            const h=value.slice(1);
            glass.go(["hyprctl","eval",'hl.config({general={col={active_border={colors={"rgba('+h+'62)","rgba('+h+'37)"},angle=45}}}})']);
          } catch(e) { console.warn("Vesper accent: unavailable"); }
        }
      }
      onExited: (_code,_status) => {
        if (glass.accentSamplePath!==glass.accentWallpaper) glass.queueAccent();
      }
    }
    readonly property string typeface: "IBM Plex Sans"
    readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) || null
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var audio: sink ? sink.audio : null
    property int osdSinkId: -1
    property int osdLastVolume: -1
    property bool osdLastMute: false
    function sampleOutput(reset) {
      const current=sink?.id ?? -1, level=Math.round((audio?.volume ?? 0)*100), muted=!!audio?.muted;
      const changed=current===osdSinkId && osdLastVolume>=0 && (osdLastVolume!==level || osdLastMute!==muted);
      osdSinkId=current; osdLastVolume=level; osdLastMute=muted;
      if (!reset && current>=0 && changed) displayLevel("volume",level,muted);
    }
    onSinkChanged: sampleOutput(true)
    Connections {
      target: glass.audio
      function onVolumesChanged() { glass.sampleOutput(false); }
      function onMutedChanged() { glass.sampleOutput(false); }
    }
    function displayLevel(kind, level, muted) {
      const amount=Number(level);
      if (!Number.isFinite(amount) || amount<0) return;
      levelOsd.kind=kind; levelOsd.amount=Math.round(amount); levelOsd.muted=muted;
      levelOsd.visible=true;
      levelOsdTimeout.restart();
    }
    Timer { id:levelOsdTimeout; interval:1550; onTriggered: levelOsd.visible=false }
    readonly property var outputs: Pipewire.nodes.values.filter(n=>!!n?.audio && n.isSink && !n.isStream)
    function outputName(node) {
      if (!node) return "Нет устройства";
      if (node.name?.startsWith("alsa_output.") && node.name.endsWith(".analog-stereo") &&
          ((node.description || "").includes("Built-in") || (node.description || "").includes("Встроенное"))) return "Динамики / проводные наушники";
      return node.description || node.nickname || node.name || "Аудиовыход";
    }
    readonly property var defaultPinIds: ["org.kde.dolphin","kitty"]
    property var pinIds: defaultPinIds.slice()
    readonly property var pins: {
      const knownApps = DesktopEntries.applications.values;
      return pinIds.map(id => appRecord(id)).filter(p => !!p);
    }
    readonly property var dockEntries: pins
    function appRecord(id) {
      const d = DesktopEntries.byId(String(id));
      return d ? {id:d.id,name:d.name,icon:d.icon,entry:d} : null;
    }
    property var installedIcons: ({})
    property string installedIconSnapshot: ""
    readonly property string iconAppFingerprint: DesktopEntries.applications.values.map(a=>a.id+":"+a.icon).sort().join("|")
    onIconAppFingerprintChanged: iconIndexDelay.restart()
    Timer { id:iconIndexDelay; interval:500; onTriggered:if (!iconIndex.running) iconIndex.running=true; else restart() }
    Timer { interval:900000; repeat:true; running:true; onTriggered:iconIndexDelay.restart() }
    Process {
      id:iconIndex
      command:["vesper-app-icons"]
      running:true
      stdout:StdioCollector { onStreamFinished: {
        try {
          if (text === glass.installedIconSnapshot) return;
          const index=JSON.parse(text);
          if (index && typeof index==="object" && !Array.isArray(index)) {
            glass.installedIcons=index;
            glass.installedIconSnapshot=text;
          }
        } catch(e) {}
      }}
    }
    function pinIcon(p) {
      if (!p) return "";
      const name=String(p.icon || "");
      if (name.startsWith("/")) return "file://" + name.split("/").map(encodeURIComponent).join("/");
      for (const key of [name,name.replace(/\.(png|svg|xpm)$/i,""),String(p.id || "")]) {
        if (key && Object.prototype.hasOwnProperty.call(glass.installedIcons,key)) return glass.installedIcons[key];
      }
      if (name) {
        const path=Quickshell.iconPath(name,true);
        if (path) return path;
      }
      if (p.mark) return Marks.icon(p.mark);
      return Qt.resolvedUrl("icons/application-fallback.svg");
    }
    function isPinned(id) { return pinIds.includes(id); }
    function setPins(ids) {
      pinIds = ids;
      pinStore.setText(JSON.stringify(ids) + "\n");
    }
    function addPin(id) {
      if (!isPinned(id) && appRecord(id)) setPins(pinIds.concat([id]));
    }
    function removePin(id) {
      if (isPinned(id)) setPins(pinIds.filter(x => x !== id));
    }
    function movePin(id, delta) {
      const i=pinIds.indexOf(id), j=Math.max(0,Math.min(pinIds.length-1,i+delta));
      if (i<0 || j===i) return;
      const next=pinIds.slice();
      next.splice(j,0,next.splice(i,1)[0]);
      setPins(next);
    }
    function matches(w, p) {
      if (!w || !p?.id) return false;
      const cls = String(w.lastIpcObject?.class || w.wayland?.appId || "");
      if (!cls) return false;
      const id=p.id.toLowerCase(), c=cls.toLowerCase();
      return c===id || DesktopEntries.byId(cls)?.id===p.id || DesktopEntries.heuristicLookup(cls)?.id===p.id
            || (id==="org.kde.dolphin" && c==="dolphin")
            || (id==="zen" && c==="zen-browser")
            || (id==="chatgpt" && /(^|[._-])chatgpt$/.test(c));
    }
    FileView {
      id: pinStore
      path: Quickshell.shellPath("dock-pins.json")
      printErrors: false
      preload: true
      atomicWrites: true
      blockWrites: true
      onLoaded: {
        try {
          const value=JSON.parse(text());
          if (Array.isArray(value) && value.every(id=>typeof id==="string"))
            glass.pinIds=Array.from(new Set(value));
        } catch(e) { console.warn("Dock pins: invalid configuration"); }
      }
      onSaveFailed: e => console.warn("Dock pins: could not save",e)
    }

    property var hiddenAppIds: []
    function isAppHidden(id) { return hiddenAppIds.includes(id); }
    function setAppHidden(id, hide) {
      if (!id || !appRecord(id) || isAppHidden(id) === hide) return;
      hiddenAppIds = hide ? hiddenAppIds.concat([id]) : hiddenAppIds.filter(x => x !== id);
      hiddenAppStore.setText(JSON.stringify(hiddenAppIds) + "\n");
    }
    FileView {
      id: hiddenAppStore
      path: Quickshell.shellPath("hidden-apps.json")
      printErrors: false
      preload: true
      atomicWrites: true
      blockWrites: true
      onLoaded: {
        try {
          const value=JSON.parse(text());
          if (Array.isArray(value) && value.every(id=>typeof id==="string"))
            glass.hiddenAppIds=Array.from(new Set(value));
        } catch(e) { console.warn("Hidden applications: invalid configuration"); }
      }
      onSaveFailed: e => console.warn("Hidden applications: could not save",e)
    }

    property var appFolders: []
    function saveAppFolders(value) {
      appFolders=value;
      appFolderStore.setText(JSON.stringify(value) + "\n");
    }
    FileView {
      id:appFolderStore
      path:Quickshell.shellPath("app-folders.json")
      printErrors:false
      preload:true
      atomicWrites:true
      blockWrites:true
      onLoaded: {
        try {
          const value=JSON.parse(text());
          if (!Array.isArray(value)) return;
          const used=new Set();
          glass.appFolders=value.filter(f=>f && typeof f.key==="string" && Array.isArray(f.members)).map(f=>{
            const members=f.members.filter(id=>{
              if (typeof id!=="string" || used.has(id)) return false;
              used.add(id); return true;
            });
            return {key:f.key,name:String(f.name || "Папка").slice(0,40),members};
          }).filter(f=>f.members.length);
        } catch(e) { console.warn("Application folders: invalid configuration"); }
      }
      onSaveFailed: e=>console.warn("Application folders: could not save",e)
    }

    function go(cmd) { Quickshell.execDetached(cmd); }
    function toggle(name) {
      if (name === "controls" && !airplaneRead.running && !airplaneBusy) airplaneRead.running=true;
      overlay = overlay === name ? "" : name;
      powerAction = "";
      if (overlay === "controls" && !brightness.running) brightness.running = true;
    }
    function tab(n) {
      overlay = "";
      Hyprland.dispatch("hl.dsp.focus({ workspace = " + n + " })");
    }
    function runPin(p) {
      if (!p) return;
      overlay="";
      const t=Hyprland.toplevels.values.find(w=>matches(w,p));
      if (t?.wayland) t.wayland.activate();
      else if (p.entry) p.entry.execute();
      else if (p.argv) go(p.argv);
    }

    FileView {
      id: wallSource
      printErrors: false
      path: Quickshell.shellPath("wallpaper-path")
      watchChanges: true
      onFileChanged: reload()
    }
    function openWallpaperPicker() { glass.toggle("wallpaper"); }
    IpcHandler {
      target: "glass"
      function screenshot(): void { glass.toggle("capture"); }
      function screenshotArea(): void { glass.toggle("captureArea"); }
      function screenshotScreen(): void { glass.takeScreenshot("screen",""); }
      function screenshotWindow(): void { glass.toggle("captureWindow"); }
      function launcher(): void { glass.toggle("apps"); }
      function shortcuts(): void { glass.toggle("shortcuts"); }
      function control(): void { glass.toggle("controls"); }
      function brightnessChanged(level: string): void {
        const n=Number(level);
        if (!/^[0-9]{1,3}$/.test(level) || n>100) return;
        glass.light=n; glass.displayLevel("brightness",n,false);
      }
      function levelStatus(): string { return (levelOsd.visible ? "shown" : "hidden")+"; "+levelOsd.kind+"; "+levelOsd.amount+"; "+levelOsd.muted; }
      function audioStatus(): string {
        return JSON.stringify({selected: glass.sink?.name || "", outputs:glass.outputs.map(n=>({name:n.name,label:glass.outputName(n)}))});
      }
      function radioStatus(): string {
        const devices=glass.btAdapter ? glass.btAdapter.devices.values.length : 0;
        return [glass.airplaneMode ? "airplane-on" : "airplane-off",glass.btAdapter ? (glass.btAdapter.enabled ? "bt-on" : "bt-off") : "no-adapter", devices].join("; ");
      }
      function close(): void { glass.overlay = ""; glass.settingsOpen=false; }
      function calendar(): void { glass.toggle("calendar"); }
      function wifi(): void { glass.toggle("wifi"); }
      function bluetooth(): void { glass.toggle("bluetooth"); }
      function spaces(): void { glass.toggle("spaces"); }
      function wallpaper(): void { glass.openWallpaperPicker(); }
      function pin(): void { glass.flipDock(); }
      function settings(page: int): void { glass.showSettings(page); }
      function settingsStatus(): string { return JSON.stringify({open:glass.settingsOpen,page:glass.settingsPage,busy:glass.settingsBusy,error:glass.settingsError,values:glass.desktopPrefs,distribution:glass.osName}); }
      function dockStatus(): string { return "shown=" + dock.shown + "; pin=" + glass.pinDock + "; empty=" + glass.deskEmpty; }
      function notifications(): void { glass.toggle("notifications"); }
      function listApps(): void { glass.toggle("apps"); }
      function pinIds(): string { return JSON.stringify(glass.pinIds); }
      function dockAdd(id: string): void { glass.addPin(id); }
      function dockRemove(id: string): void { glass.removePin(id); }
      function dockMove(id: string, delta: int): void { glass.movePin(id,delta); }
      function dockContext(id: string): void { const p=glass.appRecord(id); if (p) dock.openContext(p,dock.width/2); }
      function dockContextStatus(): string { return (dock.contextApp?.id || "")+"; shown="+dockContext.visible; }
      function alerts(): string { return "" + ccToasts.alerts.length + "; shown=" + ccToasts.visible; }
      function accentStatus(): string { return glass.accentHex; }
      function status(): string {
        return "vesper-status-button-v3; " + (glass.overlay || "closed") + "; " + glass.keyboard + "; " + (glass.wifi && glass.wifi.connected ? "wifi" : "no-wifi") + "; " + (glass.audio ? "audio" : "no-audio");
      }
    }
    component NoticeRow: Item {
      id: notice
      property var record: ({})
      property var live: null
      property bool floating: false
      readonly property var actions: live ? Array.from(live.actions) : []
      readonly property var buttons: actions.filter(a => a && a.identifier !== "default").slice(0, 3)
      readonly property var primary: actions.find(a => a && a.identifier === "default")
      signal closeRequested()
      height: noticeBody.implicitHeight + 24
      QQC.AbstractButton {
        anchors.fill: parent; hoverEnabled: true
        enabled: !!notice.primary
        Accessible.name: notice.record.title || "Открыть уведомление"
        background: Rectangle { radius: 11; color: parent.hovered || parent.activeFocus ? glass.accentTint(.14) : "transparent" }
        onClicked: notice.primary?.invoke()
      }
      Glyph { x: 13; y: 13; width: 16; height: 16; mark: "bell"; opacity: .73 }
      Column {
        id: noticeBody
        x: 40; y: 12; width: parent.width - 80; spacing: 4
        Item {
          width: parent.width; height: 16
          Label { width: parent.width - 53; text: notice.record.app || "Система"; textFormat: Text.PlainText; elide: Text.ElideRight; font.pixelSize: 11; color: "#ced3d7" }
          Label { anchors.right: parent.right; text: notice.record.time || ""; color: "#ced3d7"; font.pixelSize: 11 }
        }
        Label { width: parent.width; text: notice.record.title || "Уведомление"; textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight; font.pixelSize: 14; font.weight: Font.DemiBold }
        Label {
          width: parent.width; visible: text.length > 0
          text: notice.record.body || ""; textFormat: Text.PlainText; font.pixelSize: 13
          wrapMode: Text.Wrap; maximumLineCount: notice.floating ? 3 : 4; elide: Text.ElideRight; color: "#e1e4e6"
        }
        Row {
          width: parent.width; spacing: 4; visible: notice.buttons.length > 0
          Repeater {
            model: notice.buttons
            Pill { required property var modelData; text: modelData.text; textSize: 11; width: Math.min(implicitWidth,Math.floor((parent.width - 8)/Math.max(1,notice.buttons.length))); onClicked: modelData.invoke() }
          }
        }
      }
      Pill { x: parent.width - 35; y: 7; width: 27; height: 27; text: "×"; textSize: 17; Accessible.name: notice.floating ? "Закрыть уведомление" : "Удалить из истории"; onClicked: notice.closeRequested() }
    }
    NotificationServer {
      id: ccAlerts
      bodySupported: true
      bodyMarkupSupported: false
      actionsSupported: true
      keepOnReload: false
      persistenceSupported: false
      function entry(n) {
        return {noticeId:n.id, app:String(n.appName || "Система").slice(0,80), title:String(n.summary || "").slice(0,200),
                body:String(n.body || "").slice(0,450), time:Qt.formatTime(new Date(), "HH:mm")};
      }
      onNotification: n => {
        n.tracked = true;
        if (!n.transient) glass.noticeHistory = [entry(n)].concat(glass.noticeHistory.filter(r => r.noticeId !== n.id)).slice(0,20);
        const stack = ccAlerts.trackedNotifications.values;
        if (stack.length > 10 && stack[0] !== n) stack[0]?.expire();
      }
    }
    PanelWindow {
      id: ccToasts
      screen: glass.mainOutput
      readonly property var alerts: ccAlerts.trackedNotifications.values
      readonly property var shownAlerts: alerts.filter(n => n && (!glass.focusMode || n.urgency === NotificationUrgency.Critical)).slice(-3)
      visible: glass.overlay === "" && shownAlerts.length > 0
      anchors { top: true; right: true }
      margins { top: bar.implicitHeight + 10; right: Layout.inset(screen) }
      implicitWidth: Layout.panelWidth(screen,384); implicitHeight: Layout.fit(Math.max(72, alertStack.implicitHeight),Layout.height(screen),margins.top,12)
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.namespace: "vesper-notify"
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      color: "transparent"
      Column {
        id: alertStack
        width: parent.width; spacing: 8
        Repeater {
          model: ccAlerts.trackedNotifications
          Frost {
            id: toast
            required property var modelData
            readonly property var n: modelData
            readonly property bool urgent: n?.urgency === NotificationUrgency.Critical
            visible: ccToasts.shownAlerts.includes(n)
            deep: true; width: alertStack.width; height: toastRow.height; radius: 17
            HoverHandler { id: toastHover }
            Timer {
              interval: toast.n?.expireTimeout > 0 ? Math.max(1000,Math.min(60000,Math.round(toast.n.expireTimeout))) : 7500
              running: !!toast.n && !toastHover.hovered && toast.n.expireTimeout !== 0 && !toast.urgent
              onTriggered: toast.n?.expire()
            }
            NoticeRow {
              id: toastRow
              width: parent.width
              floating: true
              live: toast.n
              record: {
                if (!live) return {};
                const item = glass.noticeHistory.find(r => r.noticeId === live.id);
                return item || ccAlerts.entry(live);
              }
              onCloseRequested: toast.n?.dismiss()
            }
          }
        }
      }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }
    PwObjectTracker { objects: glass.sink ? [glass.sink] : [] }
    Connections {
      target: Hyprland
      function onRawEvent(e) {
        if (e.name === "activelayout") {
          const label = String(e.data).split(",").slice(1).join(",");
          glass.keyboard = /russ|рус/i.test(label) ? "RU" : "EN";
        }
      }
    }
    Process {
      id: initKeyboard
      running: true
      command: ["hyprctl", "-j", "devices"]
      stdout: StdioCollector { onStreamFinished: {
        try {
          const keys = JSON.parse(text).keyboards;
          const k = keys.find(v => v.main) || keys[0];
          if (k) glass.keyboard = /russ|рус/i.test(k.active_keymap || "") ? "RU" : "EN";
        } catch (e) {}
      } }
    }
    Process {
      id: batteryRead
      running: !glass.powerReady
      command: ["cat", "/sys/class/power_supply/BAT0/capacity", "/sys/class/power_supply/BAT0/status"]
      stdout: StdioCollector { onStreamFinished: {
        const lines = text.trim().split("\n");
        if (lines[0] !== "" && !isNaN(Number(lines[0]))) glass.batteryFallback = Math.max(0, Math.min(100, Number(lines[0])));
        glass.chargingFallback = (lines[1] || "").trim() === "Charging";
      } }
    }
    Timer { interval: 60000; running: !glass.powerReady; repeat: true; onTriggered: if (!batteryRead.running) batteryRead.running = true }
    Process {
      id: brightness
      command: ["brightnessctl", "-c", "backlight", "-m"]
      stdout: StdioCollector { onStreamFinished: {
        const m = text.match(/,(\d+)%,/);
        if (m) glass.light = Number(m[1]);
      } }
    }

    component Frost: Rectangle {
      id: frosted
      property bool deep: false
      radius: 19
      color: glass.optics ? (deep ? "#48202024" : "#391c1c20")
                          : (deep ? "#d6222227" : "#b125252a")
      border.width: 1
      border.color: glass.accentTint(glass.optics ? .26 : .31)
    }
    component SystemTip: Item {
      id: tool
      property string text: ""
      property bool active: false
      property bool above: false
      property bool quick: false
      width: 0; height: 0
      property bool showTip: false
      onActiveChanged: {
        if (active) delay.restart();
        else { delay.stop(); showTip = false; }
      }
      Timer { id: delay; interval: tool.quick ? 220 : 520; onTriggered: tool.showTip = tool.active && tool.text.length > 0 }
      LazyLoader {
        active: tool.active && tool.showTip && tool.text.length > 0
        PopupWindow {
          visible: true
          anchor.item: tool.parent
          anchor.edges: tool.above ? Edges.Top : Edges.Bottom
          anchor.gravity: tool.above ? Edges.Top : Edges.Bottom
          anchor.margins.top: tool.above ? -8 : 0
          anchor.margins.bottom: tool.above ? 0 : -8
          implicitWidth: Layout.fit(Math.min(310, Math.ceil(tipMetrics.advanceWidth)+30),Layout.width(screen),12,12)
          TextMetrics { id: tipMetrics; text: tool.text; font: tipLabel.font }
          implicitHeight: 28
          color: "transparent"
          Rectangle {
            anchors.fill: parent; radius: 11
            color: "#ec222227"; border.width: 1; border.color: glass.accentTint(.27)
            Label { id: tipLabel; anchors.fill: parent; anchors.leftMargin: 13; anchors.rightMargin: 13; text: tool.text; textFormat: Text.PlainText; elide: Text.ElideRight; font.pixelSize: 12; font.weight: Font.Medium; horizontalAlignment: Text.AlignHCenter }
          }
        }
      }
    }

    component Label: Text {
      color: glass.ink; font.family: glass.typeface; font.pixelSize: glass.chromeFont
      verticalAlignment: Text.AlignVCenter
    }
    component Pill: QQC.AbstractButton {
      id: pill
      property color fg: glass.ink
      property bool chosen: false
      property int textSize: 12
      property bool boldText: false
      property bool toggleStyle: false
      implicitWidth: toggleStyle ? 47 : Math.max(26, label.implicitWidth + 18)
      implicitHeight: toggleStyle ? 28 : 25
      hoverEnabled: true
      Accessible.role: toggleStyle ? Accessible.CheckBox : Accessible.Button
      Accessible.checkable: toggleStyle
      Accessible.checked: toggleStyle && chosen
      background: Rectangle {
        radius: pill.toggleStyle ? 14 : 7
        color: pill.toggleStyle ? (pill.chosen ? glass.accentSolid : "#424248") :
          pill.down ? glass.accentTint(.40) : pill.chosen ? glass.accentTint(.31) : (pill.hovered || pill.activeFocus) ? glass.accentTint(.21) : "transparent"
        opacity: pill.toggleStyle && !pill.enabled ? .45 : 1
        border.width: pill.toggleStyle || pill.activeFocus ? 1 : 0
        border.color: pill.hovered || pill.activeFocus ? glass.accent : glass.accentTint(.42)
        Rectangle {
          visible:pill.toggleStyle
          width:20; height:20; radius:10; color:"#f2f6fb"; anchors.verticalCenter:parent.verticalCenter
          x:pill.chosen ? parent.width-width-4 : 4
          Behavior on x { NumberAnimation { duration:glass.motionDuration(115); easing.type:Easing.OutCubic } }
        }
      }
      contentItem: Label {
        id: label; visible: !pill.toggleStyle
        text: pill.text; color: pill.fg; font.pixelSize: pill.textSize
        font.weight: pill.boldText ? Font.Bold : pill.chosen ? Font.DemiBold : Font.Medium
        horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
      }
    }
    component GlassScrollBar: QQC.ScrollBar {
      id: accentScroll
      padding:2
      implicitWidth:8
      contentItem:Rectangle {
        implicitWidth:4; implicitHeight:4; radius:2
        color:glass.accentTint(accentScroll.pressed ? .78 : accentScroll.hovered ? .59 : .34)
      }
    }
    component Glyph: Image {
      property string mark
      source: Marks.icon(mark)
      layer.enabled: mark !== "vesper-mark"
      layer.effect: MultiEffect { colorization: 1; colorizationColor: "#f4f3ef" }
      width: 17; height: 17
      sourceSize.width: Math.max(16, Math.round(width * 2)); sourceSize.height: Math.max(16, Math.round(height * 2))
      smooth: true; fillMode: Image.PreserveAspectFit
    }
    component IconButton: QQC.AbstractButton {
      id: glyphButton
      property string mark
      property string hint
      property bool chosen: false
      property bool passive: false
      focusPolicy: passive ? Qt.NoFocus : Qt.StrongFocus
      Accessible.role: passive ? Accessible.StaticText : Accessible.Button
      Accessible.name: hint
      hoverEnabled: true
      implicitWidth: 29; implicitHeight: 26
      background: Rectangle { radius: 7; color: glyphButton.passive ? "transparent" : glyphButton.down ? glass.accentTint(.39) : glyphButton.chosen || glyphButton.hovered || glyphButton.activeFocus ? glass.accentTint(.22) : "transparent" }
      Glyph { anchors.centerIn: parent; mark: glyphButton.mark; width: 16; height: 16 }
      SystemTip { text: glyphButton.hint; active: glyphButton.hovered && !glyphButton.down && glass.overlay === "" && glyphButton.hint !== "" }
    }
    component StatusBattery: Item {
      implicitWidth: 16; implicitHeight: 16
      Rectangle {
        x: 0; y: 3.5; width: 14; height: 9; radius: 2.8
        border.width: 1.5
        border.color: glass.battery <= 15 && !glass.charging ? "#ffb8ad" : glass.ink
        color: "transparent"
        Rectangle {
          x: 2.5; y: 3; height: 3
          width: Math.round(9 * Math.max(0, glass.battery) / 100)
          radius: 1; visible: width > 0 && !glass.charging
          color: glass.battery <= 15 ? "#ffb8ad" : Qt.rgba(.94,.95,.97,.71)
        }
      }
      Rectangle { x: 14; y: 6.5; width: 2; height: 3; radius: 1; color: glass.ink }
      Label {
        visible: glass.charging
        x: 0; y: 0; width: 14; height: 16
        horizontalAlignment: Text.AlignHCenter; text: "ϟ"; font.pixelSize: 10; font.bold: true
      }
    }
    component Tile: QQC.AbstractButton {
      id: tile
      property string caption
      property string detail
      implicitHeight: 56; hoverEnabled: true
      background: Rectangle { radius: 12; color: tile.hovered || tile.activeFocus ? glass.accentTint(.25) : glass.accentTint(.13); border.width: 1; border.color: glass.accentTint(.19) }
      contentItem: Column {
        leftPadding: 12; topPadding: 9; spacing: 3
        Label { text: tile.caption; font.weight: Font.DemiBold; width: tile.width - 22; elide: Text.ElideRight }
        Label { text: tile.detail; color: glass.muted; font.pixelSize: 11; width: tile.width - 22; elide: Text.ElideRight }
      }
    }
    component SliderLine: QQC.Slider {
      id: slider
      leftPadding: 0; rightPadding: 0
      from: 0; to: 1
      implicitHeight: 22
      background: Rectangle {
        x: slider.leftPadding; y: slider.topPadding + (slider.availableHeight-height)/2
        width: slider.availableWidth; height: 7; radius: 4; color: "#50505b"
        Rectangle { width: Math.max(6, slider.visualPosition * parent.width); height: parent.height; radius: 4; color: glass.accent }
      }
      handle: Rectangle {
        x: slider.leftPadding + slider.visualPosition * (slider.availableWidth-width)
        y: slider.topPadding + (slider.availableHeight-height)/2
        width: 15; height: 15; radius: 8; color: "#fafafe"
        border.width: 1; border.color: "#e2e2ea"
      }
      opacity: enabled ? 1 : 0.5
    }

    Variants {
      model: Quickshell.screens
      PanelWindow {
        required property var modelData
        screen: modelData
        visible: glass.wallpaperMode !== "@external"
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "vesper-wall"
        mask: Region {}
        color: "#17171a"
        Image { anchors.fill: parent; fillMode: Image.PreserveAspectCrop; sourceSize: Qt.size(Math.max(1,Math.ceil(parent.width*modelData.devicePixelRatio)),Math.max(1,Math.ceil(parent.height*modelData.devicePixelRatio))); cache: false; source: glass.wallpaperMode === "@external" ? "" : (glass.wallpaperMode ? Qt.resolvedUrl(glass.wallpaperMode) : ""); asynchronous: true; smooth: true }
      }
    }

    PanelWindow {
      id: bar
      screen: glass.mainOutput
      anchors { top: true; left: true; right: true }
      implicitHeight: Layout.choose(screen,28,29,34)
      color: "transparent"
      WlrLayershell.namespace: "vesper-bar"
      Rectangle { anchors.fill: parent; gradient: Gradient { GradientStop {position: 0; color: "#54000000"} GradientStop {position: 1; color: "transparent"} } }
      property var front: ToplevelManager.activeToplevel
      property var saved: null
      property int anchorX: 9
      readonly property string appName: {
        const w = leftMenu.visible ? saved : front;
        if (w?.title === "Настройки Vesper") return "Настройки Vesper";
        if (!w || !w.appId) return "Рабочий стол";
        const id = w.appId.toLowerCase();
        if (id.includes("dolphin")) return "Dolphin";
        if (id.includes("chatgpt")) return "ChatGPT";
        if (id === "zen" || id === "zen-browser") return "Zen";
        return DesktopEntries.byId(w.appId)?.name || w.appId.split(".").pop();
      }
      Row {
        id: titles
        anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
        Repeater {
          model: ["system","application","filesMenu","viewMenu","goMenu","windowMenu"]
          QQC.AbstractButton {
            id: entry
            required property string modelData
            required property int index
            height: bar.implicitHeight-2; width: index === 0 ? 35 : Math.min(Layout.choose(bar.screen,125,165,200), heading.implicitWidth + 18)
            visible: index < 2 || bar.width - indicators.width > 625 || (index <= 3 && bar.width - indicators.width > 385)
            enabled: modelData !== "application"
            Accessible.name: modelData === "system" ? "Меню Vesper" : heading.text
            hoverEnabled: enabled
            function showMenu(click) {
              if (click && glass.overlay === modelData) { glass.overlay = ""; return; }
              if (!leftMenu.visible) bar.saved = bar.front;
              bar.anchorX = Math.round(titles.x + x);
              if (glass.overlay !== modelData) glass.toggle(modelData);
            }
            onClicked: showMenu(true)
            onHoveredChanged: if (hovered && leftMenu.visible && glass.powerAction === "") showMenu(false)
            background: Rectangle { radius: 7; color: glass.overlay === entry.modelData ? glass.accentTint(.29) : "transparent" }
            Glyph { anchors.centerIn: parent; mark: "vesper-mark"; visible: entry.index === 0; width: 17; height: 18 }
            Label {
              id: heading; anchors.centerIn: parent; width: parent.width - 14; horizontalAlignment: Text.AlignHCenter
              text: ["",bar.appName,"Файл","Вид","Переход","Окно"][entry.index]
              font.weight: entry.index === 1 ? Font.Bold : Font.Medium
              textFormat: Text.PlainText; elide: Text.ElideRight; style: Text.Raised; styleColor: "#49000000"
            }
          }
        }
      }
      Row {
        id: indicators
        anchors { right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
        spacing: 0
        Item {
          id: trayGroup
          visible: trayItems.count > 0
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(trayRow.implicitWidth + 12, Math.max(45,Math.round(bar.width*.28))); height: 24
          Rectangle { anchors.fill: parent; radius: 8; color: "#15ffffff"; border.width: 1; border.color: "#21ffffff" }
          Flickable {
            id: trayStrip
            anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
            contentWidth: trayRow.implicitWidth; contentHeight: height
            clip: true; interactive: contentWidth > width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            Row {
              id: trayRow
              height: trayStrip.height
              spacing: 2
            Repeater {
              id: trayItems
              onCountChanged: trayRefresh.restart()
              model: SystemTray.items
              Item {
                id: tray
                required property var modelData
                width: 23; height: 24
                Accessible.role: Accessible.Button
                Accessible.name: glass.trayAppName(tray.modelData)
                readonly property bool menuOnLeft: tray.modelData.onlyMenu || (tray.modelData.hasMenu && glass.trayMenuOnlyIds.includes(tray.modelData.id))
                function showTrayMenu() {
                  if (!tray.modelData.hasMenu || !tray.modelData.menu) return;
                  const xy=tray.mapToItem(bar.contentItem, Math.round(width/2), height+5);
                  trayPopup.show(tray.modelData,xy.x);
                }
                Accessible.onPressAction: if (tray.menuOnLeft) tray.showTrayMenu(); else tray.modelData.activate()
                Rectangle { anchors.fill: parent; radius: 7; color: trayClicks.containsMouse || (trayPopup.visible && trayPopup.entry === tray.modelData) ? glass.accentTint(.20) : "transparent" }
                IconImage { anchors.centerIn: parent; implicitSize: 15; source: tray.modelData.icon }
                MouseArea {
                  id: trayClicks
                  anchors.fill: parent; hoverEnabled: true
                  acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                  onClicked: mouse => {
                    if (mouse.button === Qt.RightButton || (mouse.button === Qt.LeftButton && tray.menuOnLeft)) tray.showTrayMenu();
                    else if (mouse.button === Qt.MiddleButton) tray.modelData.secondaryActivate();
                    else if (mouse.button === Qt.LeftButton) tray.modelData.activate();
                  }
                  onWheel: wheel => {
                    const x=Math.round(wheel.angleDelta.x), y=Math.round(wheel.angleDelta.y);
                    if (x || y) tray.modelData.scroll(Math.abs(x)>Math.abs(y) ? x : y,Math.abs(x)>Math.abs(y));
                  }
                }
              }
            }
          }
        }
        }
        Item {
          visible: trayGroup.visible
          width: Layout.choose(bar.screen,14,26,30); height: parent.height
          Rectangle { width: 1; height: 13; anchors.centerIn: parent; color: "#36dee6ee" }
        }
        Pill { text: glass.keyboard; boldText: true; fg: "#f5f5fa"; onClicked: glass.go(["hyprctl","switchxkblayout","all","next"]) }
        IconButton { mark: "bell"; hint: "Уведомления"; chosen: glass.overlay === "notifications"; onClicked: glass.toggle("notifications") }
        QQC.AbstractButton {
          id: systemStatus
          objectName: "systemStatus"
          anchors.verticalCenter: parent.verticalCenter
          implicitWidth: systemStatusIcons.implicitWidth + 18
          width: implicitWidth; height: 25
          hoverEnabled: true
          readonly property bool isOpen: ["controls", "wifi", "bluetooth", "outputs"].includes(glass.overlay)
          readonly property bool hasBluetooth: !!glass.btAdapter
          readonly property bool bluetoothOn: !!glass.btAdapter?.enabled
          readonly property bool bluetoothConnected: bluetoothOn && !!glass.btAdapter?.devices.values.some(d => d.connected)
          readonly property bool muted: !!glass.audio?.muted || (glass.audio?.volume ?? 0) <= 0
          Accessible.name: "Пункт управления" + (glass.battery >= 0 ? ", заряд " + glass.battery + "%" : "")
          onClicked: glass.toggle("controls")
          background: Rectangle {
            radius: height / 2
            color: systemStatus.down ? glass.accentTint(.33)
              : systemStatus.isOpen ? glass.accentTint(.24)
              : systemStatus.hovered || systemStatus.activeFocus ? glass.accentTint(.15) : "transparent"
          }
          Row {
            id: systemStatusIcons
            anchors.centerIn: parent
            spacing: 7
            Glyph {
              objectName: "statusWifi"
              anchors.verticalCenter: parent.verticalCenter
              mark: glass.airplaneMode && !Networking.wifiEnabled ? "plane" : "wifi"
              width: 15; height: 15
              opacity: glass.wifi?.connected || mark === "plane" ? 1 : .48
            }
            Glyph {
              objectName: "statusBluetooth"
              anchors.verticalCenter: parent.verticalCenter
              visible: systemStatus.hasBluetooth
              mark: "bluetooth"
              width: 15; height: 15
              opacity: systemStatus.bluetoothConnected ? 1 : systemStatus.bluetoothOn ? .93 : .74
            }
            Glyph {
              objectName: "statusAudio"
              anchors.verticalCenter: parent.verticalCenter
              visible: !!glass.audio
              mark: "volume"; width: 15; height: 15
              opacity: systemStatus.muted ? .48 : 1
            }
            Row {
              objectName: "statusBattery"
              anchors.verticalCenter: parent.verticalCenter
              visible: glass.battery >= 0
              leftPadding: 2
              spacing: 7
              StatusBattery { anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16 }
              Label {
                id: batteryPercent
                anchors.verticalCenter: parent.verticalCenter
                text: glass.battery + "%"; font.pixelSize: 12; font.weight: Font.DemiBold
              }
            }
          }
        }
        Pill { textSize: 13; boldText: true; text: (bar.width < 1024 ? "" : clock.date.toLocaleDateString(Qt.locale("ru_RU"), "ddd d MMM") + "  ") + Qt.formatTime(clock.date, "HH:mm"); chosen: glass.overlay === "calendar"; onClicked: glass.toggle("calendar") }
      }
    }

    PanelWindow {
      id: trayPopup
      screen: glass.mainOutput
      Item {
        id:trayPopupReveal
        width:0; height:0
        property string token:trayPopup.visible ? "tray:"+String(trail.length) : "" 
        property real level:1
        readonly property bool running:trayPopupRevealAnimation.running
        readonly property int duration:glass.motionDuration(135)
        NumberAnimation { id:trayPopupRevealAnimation; target:trayPopupReveal; property:"level"; from:0.54; to:1; duration:trayPopupReveal.duration; easing.type:Easing.OutCubic }
        onTokenChanged: { trayPopupRevealAnimation.stop(); if (token) trayPopupRevealAnimation.start(); else level=1; }
      }
      Binding { target:trayPopup.contentItem; property:"opacity"; value:trayPopupReveal.level }
      visible: glass.overlay === "tray" && !!entry?.menu
      property var entry: null
      property var trail: []
      property int positionX: 0
      property int rowIndex: 0
      readonly property string entryTitle: glass.trayAppName(entry)
      readonly property string heading: trail.length ? clean(trail[trail.length-1]?.text) : entryTitle
      readonly property var actions: entries.children.values
      function clean(value) { return String(value || "").replace(/&&/g,"\u0001").replace(/&/g,"").replace(/\u0001/g,"&").replace(/^_/,""); }
      function show(item, x) {
        if (visible && entry === item) { glass.overlay=""; return; }
        entry=item; trail=[]; positionX=Math.round(x); rowIndex=0;
        glass.overlay="tray";
        Qt.callLater(() => { if (visible) trayView.forceActiveFocus(); });
      }
      function back() {
        if (!trail.length) { glass.overlay=""; return; }
        trail=trail.slice(0,-1); rowIndex=0; trayView.positionViewAtBeginning();
      }
      function select(step) {
        const n=actions.length;
        if (!n) return;
        for (let i=1;i<=n;i++) {
          const index=(rowIndex+step*i+n*2)%n;
          if (!actions[index]?.isSeparator && actions[index]?.enabled) {
            rowIndex=index; trayView.positionViewAtIndex(index,ListView.Contain); break;
          }
        }
      }
      function invoke(action) {
        if (!action || action.isSeparator || !action.enabled) return;
        if (action.hasChildren) {
          trail=trail.concat([action]); rowIndex=0; trayView.positionViewAtBeginning();
        } else {
          action.triggered();
          glass.overlay="";
        }
      }
      anchors { top:true; left:true }
      margins { top:bar.implicitHeight+7; left:Math.max(8,Math.min(Layout.width(screen)-implicitWidth-8,positionX-implicitWidth/2)) }
      exclusionMode:ExclusionMode.Ignore
      color:"transparent"
      implicitWidth: Layout.panelWidth(screen,268)
      implicitHeight: Layout.fit(Math.max(92,trayView.contentHeight+59),Layout.height(screen),margins.top,12)
      WlrLayershell.namespace:"vesper-menu"
      WlrLayershell.layer:WlrLayer.Overlay
      WlrLayershell.keyboardFocus:visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
      HyprlandFocusGrab { active:trayPopup.visible; windows:[trayPopup,bar]; onCleared: if (trayPopup.visible) glass.overlay="" }
      QsMenuOpener { id:entries; menu:trayPopup.visible ? (trayPopup.trail.length ? trayPopup.trail[trayPopup.trail.length-1] : trayPopup.entry?.menu) : null }
      Frost { anchors.fill:parent; radius:17; deep:true }
      Column {
        anchors.fill:parent; anchors.margins:9; spacing:5
        Item {
          width:parent.width; height:30
          Pill {
            visible:trayPopup.trail.length>0; width:27; height:29; text:"‹"; textSize:21
            Accessible.name:"Назад"; onClicked:trayPopup.back()
          }
          Label {
            x:trayPopup.trail.length ? 35 : 9; width:parent.width-x-32; height:parent.height
            font.pixelSize:14; font.weight:Font.DemiBold
            text:trayPopup.heading; textFormat:Text.PlainText; elide:Text.ElideRight
          }
          Pill {
            text:"×"; textSize:17; width:25; anchors.right:parent.right
            Accessible.name:"Закрыть меню"; onClicked:glass.overlay=""
          }
        }
        Rectangle { width:parent.width; height:1; color:"#23ffffff" }
        ListView {
          id:trayView
          width:parent.width; height:Math.max(29, trayPopup.height-59)
          clip:true; spacing:1
          model: entries.children
          Keys.onPressed: e => {
            if (e.key===Qt.Key_Escape || e.key===Qt.Key_Left) trayPopup.back();
            else if (e.key===Qt.Key_Down) trayPopup.select(1);
            else if (e.key===Qt.Key_Up) trayPopup.select(-1);
            else if ([Qt.Key_Right,Qt.Key_Return,Qt.Key_Enter,Qt.Key_Space].includes(e.key)) trayPopup.invoke(trayPopup.actions[trayPopup.rowIndex]);
            else return;
            e.accepted=true;
          }
          QQC.ScrollBar.vertical:GlassScrollBar { policy:QQC.ScrollBar.AsNeeded }
          Label { anchors.centerIn:parent; visible:trayView.count===0; text:"Нет доступных действий"; color:glass.muted; font.pixelSize:12 }
          delegate:QQC.AbstractButton {
            id:trayAction
            required property var modelData
            required property int index
            readonly property bool separator:modelData.isSeparator
            width:trayView.width-2; height:separator ? 8 : 32
            enabled:!separator && modelData.enabled
            hoverEnabled:true; focusPolicy:Qt.NoFocus
            Accessible.name:trayPopup.clean(modelData.text)
            onHoveredChanged: if (hovered) trayPopup.rowIndex=index
            onClicked:trayPopup.invoke(modelData)
            background:Rectangle { radius:8; color:trayAction.enabled && (trayAction.hovered || (trayView.activeFocus && trayPopup.rowIndex===trayAction.index)) ? glass.accentTint(.23) : "transparent" }
            Rectangle { visible:trayAction.separator; anchors.centerIn:parent; width:parent.width-18; height:1; color:"#20ffffff" }
            Label {
              x:9; width:16; height:parent.height
              text: modelData.checkState===Qt.Checked ? "✓" : modelData.checkState===Qt.PartiallyChecked ? "–" : ""
              visible:!trayAction.separator; color:glass.accent
            }
            Label {
              x:28; width:parent.width-49; height:parent.height; visible:!trayAction.separator
              text:trayAction.Accessible.name; textFormat:Text.PlainText; elide:Text.ElideRight
              color:trayAction.enabled ? glass.ink : "#898990"
            }
            Label { x:parent.width-20; height:parent.height; visible:!trayAction.separator && modelData.hasChildren; text:"›"; color:glass.muted }
          }
        }
      }
    }

    PanelWindow {
      id: dock
      screen: glass.mainOutput
      anchors { bottom: true }
      color: "transparent"
      implicitHeight: Layout.choose(screen,130,148,160)
      implicitWidth: Layout.fit(widthForDock + 32,displayWidth,4,4)
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "vesper-dock"
      WlrLayershell.layer: WlrLayer.Top
      property real mouseX: -600
      property bool retain: false
      property var contextApp: null
      property real contextX: 0
      property var draggedPin: null
      property point dragPoint: Qt.point(-100, -100)
      readonly property int dropIndex: draggedPin && dragPoint.x >= dock.step && dragPoint.x < dividerAt * dock.step
          && dragPoint.y >= -40 && dragPoint.y <= dockRow.height + 12 ? Math.floor(dragPoint.x / dock.step) : -1
      function cancelReorder() { draggedPin = null }
      function finishReorder() {
        const id = draggedPin?.id, otherId = items[dropIndex]?.id, canDrop = shown;
        draggedPin = null;
        if (!id || !otherId || id === otherId || !canDrop) return;
        const from = glass.pinIds.indexOf(id), to = glass.pinIds.indexOf(otherId);
        if (from >= 0 && to >= 0) glass.movePin(id, to - from);
      }
      onInFullscreenChanged: if (inFullscreen) { contextApp = null; cancelReorder(); }
      function openContext(record, x) {
        glass.overlay = ""
        contextApp = record
        contextX = x
      }
      readonly property bool inFullscreen: Number(Hyprland.activeToplevel?.lastIpcObject?.fullscreen ?? 0) > 0
      readonly property bool shown: !inFullscreen && glass.overlay !== "apps" && (glass.pinDock || glass.deskEmpty || retain || !!contextApp || !!draggedPin)
      readonly property var apps: glass.dockEntries || []
      readonly property int maxSlots: Layout.dockSlots(screen)
      readonly property bool overflow: apps.length + 3 > maxSlots
      readonly property int pageSize: Math.max(1,maxSlots-5)
      readonly property int pages: overflow ? Math.ceil(apps.length/pageSize) : 1
      readonly property int page: Math.min(pages-1,requestedPage)
      property int requestedPage: 0
      onPagesChanged: requestedPage = page
      readonly property var items: [{mark:"search",name:"Поиск"}].concat(
        overflow ? apps.slice(page*pageSize,(page+1)*pageSize) : apps,
        overflow ? [{mark:"previous",name:"Предыдущая страница дока"},{mark:"next",name:"Следующая страница дока"}] : [],
        [{mark:"download",name:"Загрузки"},{mark:"trash",name:"Корзина"}])
      readonly property int dividerAt: items.length-2
      readonly property real displayWidth: Layout.width(screen)
      readonly property real screenOffsetX: Math.floor((displayWidth - width) / 2)
      readonly property real step: Math.min(Layout.choose(screen,50,56,66),Math.max(18,Math.floor((displayWidth-68)/items.length)))
      readonly property real normalWidth: step*items.length+14
      readonly property real widthForDock: normalWidth + 16
      mask: Region { item: hitZone }
      Timer {
        id: disappear; interval: 245
        onTriggered: { dock.retain = false; dock.mouseX = -600 }
      }
      Item {
        anchors.fill: parent
        HoverHandler {
          onPointChanged: if (hovered) dock.mouseX = point.position.x
          onHoveredChanged: if (hovered) { disappear.stop(); dock.retain = true; dock.mouseX = point.position.x } else disappear.restart()
        }
        Item {
          id: hitZone
          anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
          width: dock.widthForDock
          height: dock.inFullscreen ? 0 : dock.shown ? (dock.retain ? Math.max(101,dock.step+45) : Math.max(74,dock.step+18)) : 3
        }
        Item {
          id: shelf
          anchors.horizontalCenter: parent.horizontalCenter
          width: dock.widthForDock
          height: Math.max(96,dock.step+30)
          y: dock.shown ? dock.height-height-5 : dock.height+46
          enabled: dock.shown
          Behavior on y { NumberAnimation { duration:glass.motionDuration(218); easing.type: Easing.OutCubic } }
          Rectangle {
            anchors.fill: rail
            anchors.topMargin: 2; anchors.bottomMargin: -3
            color: "#1d000000"; radius: rail.radius
          }
          Rectangle {
            id: rail
            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
            height: dock.step + 12; radius: 21
            color: glass.optics ? "#35202020" : "#b02b2b2e"
            border.width: 1; border.color: glass.accentTint(glass.optics ? .24 : .37)
          }
          Row {
            id: dockRow
            height: dock.step+5
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 4 }
            Repeater {
              model: dock.items
              QQC.AbstractButton {
                id: shortcut
                background: null
                required property var modelData
                required property int index
                readonly property int space: index === dock.dividerAt ? 14 : 0
                readonly property real originX: (dock.width-dock.normalWidth)/2+(index+.5)*dock.step+(index>=dock.dividerAt?14:0)
                readonly property real distance: (dock.mouseX-originX)/dock.step
                readonly property real lift: modelData.mark !== "search" && dock.retain && !dock.contextApp && !dock.draggedPin ? Math.exp(-.6 * distance * distance) : 0
                property real zoom: lift
                Behavior on zoom { NumberAnimation { duration:glass.motionDuration(109); easing.type: Easing.OutCubic } }
                width: dock.step + space
                height: dock.step+5
                hoverEnabled: true
                Accessible.name: modelData.name || ""
                readonly property bool pageControl: modelData.mark === "previous" || modelData.mark === "next"
                enabled: !pageControl || (modelData.mark === "previous" ? dock.page > 0 : dock.page + 1 < dock.pages)
                readonly property bool opened: !!modelData.id && Hyprland.toplevels.values.some(w => glass.matches(w, modelData))
                z: zoom
                Rectangle {
                  visible: shortcut.space>0
                  width: 1; height: dock.step*.72; color: "#50ffffff"
                  x: 6; anchors.bottom: parent.bottom; anchors.bottomMargin: 9
                }
                Image {
                  anchors.horizontalCenter: parent.horizontalCenter
                  anchors.horizontalCenterOffset: shortcut.space/2
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: (rail.height - Math.max(19, dock.step - 10))/2 - dockRow.anchors.bottomMargin + Math.round(8*shortcut.zoom) - (shortcut.down && shortcut.modelData.mark !== "search" ? 3 : 0)
                  width: Math.max(19,shortcut.width-shortcut.space-10) + Math.round(10*shortcut.zoom); height: width
                  fillMode: Image.PreserveAspectFit
                  sourceSize.width: 168; sourceSize.height: 168
                  visible: !shortcut.pageControl
                  source: visible ? glass.pinIcon(shortcut.modelData) : ""
                  opacity: dock.draggedPin && dock.draggedPin.id === shortcut.modelData.id ? .25 : shortcut.down ? .70 : 1
                  smooth: true; mipmap: true
                }
                Rectangle {
                  visible: shortcut.opened; width: 4; height: 4; radius: 2; color: "#f6f6f8"
                  anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom
                }
                Rectangle {
                  anchors.fill: parent; anchors.margins: 2; radius: 11
                  visible: !!dock.draggedPin && dock.dropIndex === shortcut.index && dock.draggedPin.id !== shortcut.modelData.id
                  color: "transparent"; border.width: 1; border.color: glass.accentTint(.85)
                }
                Label { visible:shortcut.pageControl; anchors.centerIn:parent; text:shortcut.modelData.mark === "previous" ? "‹" : "›"; font.pixelSize:20; opacity:shortcut.enabled ? 1 : .35 }
                SystemTip { text: shortcut.modelData.name || ""; active: shortcut.hovered && !shortcut.down && !dock.contextApp && !dock.draggedPin; above: true }
                DragHandler {
                  id: pinDrag
                  target: null
                  enabled: !!shortcut.modelData.id && !dock.contextApp
                  acceptedButtons: Qt.LeftButton
                  cursorShape: active ? Qt.ClosedHandCursor : Qt.ArrowCursor
                  onCentroidChanged: if (active) dock.dragPoint = shortcut.mapToItem(dockRow, centroid.position.x, centroid.position.y)
                  onActiveChanged: {
                    if (active) {
                      dock.dragPoint = shortcut.mapToItem(dockRow, centroid.position.x, centroid.position.y);
                      dock.draggedPin = shortcut.modelData;
                    } else if (dock.draggedPin?.id === shortcut.modelData.id) {
                      Qt.callLater(dock.finishReorder);
                    }
                  }
                  onCanceled: if (dock.draggedPin?.id === shortcut.modelData.id) dock.cancelReorder()
                }
                TapHandler {
                  acceptedButtons: Qt.RightButton
                  enabled: !!shortcut.modelData.id
                  onTapped: (_point, _button) => {
                    const where = shortcut.mapToItem(dockRow.parent.parent,shortcut.width/2,0)
                    dock.openContext(shortcut.modelData,where.x)
                  }
                }
                onClicked: {
                  if (dock.draggedPin) return
                  dock.contextApp = null
                  if (modelData.mark === "search") { glass.toggle("apps"); return }
                  if (pageControl) { dock.requestedPage = dock.page + (modelData.mark === "previous" ? -1 : 1); return }
                  if (modelData.id) { glass.runPin(modelData); return }
                  glass.overlay = ""
                  const folder = modelData.mark === "trash" ? "trash:/" : String(StandardPaths.writableLocation(StandardPaths.DownloadLocation))
                  glass.go(["vesper-files",folder])
                }
              }
            }
          }
          Image {
            visible: !!dock.draggedPin
            x: dockRow.x + dock.dragPoint.x - width/2
            y: dockRow.y + dock.dragPoint.y - height/2
            width: Math.max(19, dock.step - 4); height: width
            source: dock.draggedPin ? glass.pinIcon(dock.draggedPin) : ""
            fillMode: Image.PreserveAspectFit
            sourceSize.width: 168; sourceSize.height: 168
            opacity: dock.dropIndex >= 0 ? .98 : .55
            smooth: true; mipmap: true; z: 25
          }
        }
      }
    }

    PanelWindow {
      id: dockContext
      screen: dock.screen
      Item {
        id:dockContextReveal
        width:0; height:0
        property string token:dockContext.visible ? "dock-context" : "" 
        property real level:1
        readonly property bool running:dockContextRevealAnimation.running
        readonly property int duration:glass.motionDuration(135)
        NumberAnimation { id:dockContextRevealAnimation; target:dockContextReveal; property:"level"; from:0.54; to:1; duration:dockContextReveal.duration; easing.type:Easing.OutCubic }
        onTokenChanged: { dockContextRevealAnimation.stop(); if (token) dockContextRevealAnimation.start(); else level=1; }
      }
      Binding { target:dockContext.contentItem; property:"opacity"; value:dockContextReveal.level }
      visible: !!dock.contextApp && !dock.inFullscreen
      readonly property string appId: dock.contextApp?.id || ""
      readonly property bool pinned: appId !== "" && glass.isPinned(appId)
      readonly property int pinIndex: glass.pins.findIndex(p => p.id === appId)
      anchors { bottom: true; left: true }
      margins { bottom: Math.max(78,dock.step+29); left: Math.max(6,Math.min(dock.displayWidth-implicitWidth-6,dock.screenOffsetX+dock.contextX-implicitWidth/2)) }
      color: "transparent"
      implicitWidth: Layout.panelWidth(screen,216)
      implicitHeight: Layout.fit(dockContextBody.implicitHeight+12,Layout.height(screen),12,margins.bottom)
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "vesper-menu"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
      HyprlandFocusGrab { active: dockContext.visible; windows: [dockContext,dock]; onCleared: if (dockContext.visible) dock.contextApp = null }
      Shortcut { sequence: "Escape"; enabled: dockContext.visible; onActivated: dock.contextApp = null }
      Frost { anchors.fill: parent; radius: 15; deep: true }
      Column {
        id: dockContextBody
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
        spacing: 2
        Text {
          x: 10; width: parent.width-20; height: 24
          verticalAlignment: Text.AlignVCenter
          text: dock.contextApp?.name || ""
          color: glass.muted; elide: Text.ElideRight
          font.family: glass.typeface; font.pixelSize: 12
        }
        Repeater {
          model: [
            { label: "Открепить от дока", action: "pin", available: dockContext.pinned },
            { label: "Сдвинуть влево", action: "left", available: dockContext.pinIndex > 0 },
            { label: "Сдвинуть вправо", action: "right", available: dockContext.pinIndex >= 0 && dockContext.pinIndex < glass.pins.length-1 }
          ]
          QQC.AbstractButton {
            id: dockAction
            required property var modelData
            width: parent.width; height: 30
            hoverEnabled: true
            enabled: modelData.available
            background: Rectangle { radius: 7; color: dockAction.hovered ? glass.accentTint(.20) : "transparent" }
            contentItem: Text {
              text: dockAction.modelData.label
              color: dockAction.enabled ? glass.ink : "#77838a93"
              leftPadding: 8; verticalAlignment: Text.AlignVCenter
              font.family: glass.typeface; font.pixelSize: 13
            }
            onClicked: {
              const app = dock.contextApp
              const isPinned = dockContext.pinned
              dock.contextApp = null
              if (!app) return
              if (modelData.action === "pin") { if (isPinned) glass.removePin(app.id) }
              else glass.movePin(app.id,modelData.action === "left" ? -1 : 1)
            }
          }
        }
      }
    }

    PanelWindow {
      id: leftMenu
      screen: glass.mainOutput
      Item {
        id:leftMenuReveal
        width:0; height:0
        property string token:leftMenu.visible ? glass.overlay : "" 
        property real level:1
        readonly property bool running:leftMenuRevealAnimation.running
        readonly property int duration:glass.motionDuration(145)
        NumberAnimation { id:leftMenuRevealAnimation; target:leftMenuReveal; property:"level"; from:0.54; to:1; duration:leftMenuReveal.duration; easing.type:Easing.OutCubic }
        onTokenChanged: { leftMenuRevealAnimation.stop(); if (token) leftMenuRevealAnimation.start(); else level=1; }
      }
      Binding { target:leftMenu.contentItem; property:"opacity"; value:leftMenuReveal.level }
      visible: ["system","filesMenu","viewMenu","goMenu","windowMenu","spaces"].includes(glass.overlay)
      anchors { top: true; left: true }
      margins { top: bar.implicitHeight+3; left: glass.overlay === "spaces" ? 11 : Math.max(8, Math.min(bar.width - implicitWidth - 8,bar.anchorX)) }
      exclusionMode: ExclusionMode.Ignore
      color: "transparent"
      implicitWidth: Layout.panelWidth(screen,268); implicitHeight: Layout.fit(menuBody.implicitHeight+12,Layout.height(screen),margins.top,12)
      WlrLayershell.namespace: "vesper-menu"
      WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
      HyprlandFocusGrab { active: leftMenu.visible; windows: [leftMenu,bar]; onCleared: if (leftMenu.visible) glass.overlay = "" }
      Shortcut { sequence: "Escape"; enabled: leftMenu.visible; onActivated: glass.overlay = "" }
      onVisibleChanged: if (!visible) glass.powerAction = ""
      Frost { anchors.fill: parent; deep: true; radius: 17 }
      readonly property var actions: {
        const w = bar.saved;
        const sep = [];
        const close = ["Закрыть окно", "close", "SUPER + "+(glass.desktopPrefs.close==="BackSpace" ? "Backspace" : glass.desktopPrefs.close)];
        const full = [w?.fullscreen ? "Выйти из полноэкранного режима" : "Во весь экран","fullscreen"];
        const files = ["Новое окно Dolphin","newfolder"];
        const desk = ["Рабочие столы","spaces"];
        const snap = ["Снимок экрана…","capture","Print Screen"];
        const wall = ["Сменить обои…","wall","SUPER + ALT + W"];
        const pin = ["Закрепить док","pin","SUPER + ALT + D",glass.pinDock];
        if (glass.powerAction) return [["Отмена","cancel"],[({"suspend":"Перейти в режим сна","reboot":"Перезагрузить компьютер","poweroff":"Выключить компьютер"})[glass.powerAction],"confirm"]];
        switch (glass.overlay) {
          case "system": return [["Настройки Vesper…","vesperSettings"],snap,sep,["Режим сна…","suspend"],["Перезагрузить…","reboot"],["Выключить…","poweroff"]];
          case "filesMenu": return [files,["Новый терминал","term","SUPER + "+(glass.desktopPrefs.terminal==="Return" ? "Enter" : glass.desktopPrefs.terminal)]];
          case "viewMenu": return [desk,sep,wall,pin];
          case "goMenu": return [["Домой","home"],["Документы","docs"],["Изображения","pics"],sep,["Компьютер","rootdir"]];
          case "spaces": return Array.from({length:6},(_,i)=>["Рабочий стол "+(i+1),"tab","",Hyprland.focusedWorkspace?.id === i+1,i+1]);
          case "windowMenu": {
            const rows = (w ? [full,close] : []).concat(ToplevelManager.toplevels.values.filter(t=>!!t).slice(0,12).map(t=>[t.title || t.appId || "Окно","focus","",w===t,t]));
            return rows.length ? rows : [["Нет открытых окон","noop"]];
          }
          default: return [];
        }
      }
      function run(row) {
        const id=row[1], w=bar.saved, action=glass.powerAction;
        if (id==="cancel") { glass.powerAction=""; return; }
        if (id==="vesperSettings") { glass.showSettings(0); return; }
        if (["poweroff","reboot","suspend"].includes(id)) { glass.powerAction=id; return; }
        if (["spaces","capture"].includes(id)) { glass.toggle(id); return; }
        glass.overlay="";
        if (id==="confirm" && ["poweroff","reboot","suspend"].includes(action)) glass.go(["systemctl",action]);
        else if (id==="focus" && row[4]) row[4].activate();
        else if (id==="close" && w) w.close();
        else if (id==="fullscreen" && w) w.fullscreen=!w.fullscreen;
        else if (id==="pin") glass.flipDock();
        else if (id==="wall") glass.openWallpaperPicker();
        else if (id==="tab") glass.tab(row[4]);
        else if (id==="term") glass.go(["kitty"]);
        else if (id==="newfolder") glass.go(["vesper-files","--new-window"]);
        else {
          const paths={home:StandardPaths.writableLocation(StandardPaths.HomeLocation), docs:StandardPaths.writableLocation(StandardPaths.DocumentsLocation), pics:StandardPaths.writableLocation(StandardPaths.PicturesLocation), rootdir:"file:///"};
          if (paths[id]) glass.go(["vesper-files",String(paths[id])]);
        }
      }
      readonly property bool systemMenu: glass.overlay === "system"
      readonly property var marks: ({ vesperSettings:"control", capture:"work", wall:"sun", pin:"work",
                                      spaces:"work", suspend:"moon", reboot:"reboot",
                                      poweroff:"power", confirm:"power" })
      Column {
        id: menuBody; x:6; y:6; width:parent.width-12
        Item {
          width: parent.width; height: visible ? 50 : 0; visible: leftMenu.systemMenu
          Rectangle {
            x:8; y:7; width:32; height:32; radius:9; color:glass.accentTint(.18)
            Glyph { anchors.centerIn: parent; mark:"vesper-mark"; width:21; height:21 }
          }
          Column {
            anchors { left:parent.left; leftMargin:50; right:parent.right; rightMargin:7; top:parent.top; topMargin:7 }
            spacing:1
            Label { width:parent.width; text:"Vesper"; font.pixelSize:15; font.weight:Font.DemiBold }
            Label {
              width:parent.width; text:glass.powerAction ? "Подтверждение действия" : glass.osName
              Accessible.name:glass.powerAction ? text : glass.osPrettyName
              color:"#bbc3cd"; font.pixelSize:11; elide:Text.ElideRight; textFormat:Text.PlainText
            }
          }
          Rectangle { x:9; anchors.bottom:parent.bottom; anchors.bottomMargin:4; width:parent.width-18; height:1; color:"#22ffffff" }
        }
        Repeater {
          model: leftMenu.actions
          QQC.AbstractButton {
            id: option
            required property var modelData
            width: menuBody.width; height: enabled ? 27 : 8; hoverEnabled:true
            enabled: modelData.length > 0
            onClicked: leftMenu.run(modelData)
            background: Rectangle { radius:8; color: option.enabled && option.down ? glass.accentTint(.31) : option.enabled && (option.hovered || option.activeFocus) ? glass.accentTint(.23) : "transparent" }
            Rectangle { visible: !option.enabled; anchors.centerIn: parent; width:parent.width-15; height:1; color:"#20ffffff" }
            Glyph {
              x:9; anchors.verticalCenter:parent.verticalCenter; width:14; height:14
              visible: leftMenu.systemMenu && !!leftMenu.marks[option.modelData[1]]
              mark: visible ? leftMenu.marks[option.modelData[1]] : "vesper-mark"
              opacity:0.76
            }
            Label { x:8; height:parent.height; text: !leftMenu.systemMenu && option.modelData[3] ? "✓" : ""; color:glass.accent }
            Label { x:leftMenu.systemMenu ? 31 : 22; width:parent.width-x-17-keyHint.width; height:parent.height; text:option.modelData[0] || ""; textFormat:Text.PlainText; elide:Text.ElideRight }
            Label { id:keyHint; anchors.right:parent.right; anchors.rightMargin:10; height:parent.height; font.pixelSize:12; opacity:0.73; text:(leftMenu.systemMenu && option.modelData[3] ? "✓   " : "") + (option.modelData[2] || "") }
          }
        }
      }
    }

    LazyLoader {
      active: glass.wifiActionBusy || ["controls","calendar","wifi","notifications","bluetooth","outputs"].includes(glass.overlay)
      PanelWindow {
        id: panel
        screen: glass.mainOutput
        Item {
          id:panelReveal
          width:0; height:0
          property string token:panel.visible ? glass.overlay : "" 
          property real level:1
          readonly property bool running:panelRevealAnimation.running
          readonly property int duration:glass.motionDuration(176)
          NumberAnimation { id:panelRevealAnimation; target:panelReveal; property:"level"; from:0.5; to:1; duration:panelReveal.duration; easing.type:Easing.OutCubic }
          onTokenChanged: { panelRevealAnimation.stop(); if (token) panelRevealAnimation.start(); else level=1; }
        }
        Binding { target:panel.contentItem; property:"opacity"; value:panelReveal.level }
        visible: ["controls","calendar","wifi","notifications","bluetooth","outputs"].includes(glass.overlay)
        anchors { top: true; right: true }
        margins { top: bar.implicitHeight+3; right: Layout.inset(screen) }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        implicitWidth: Layout.panelWidth(screen,["wifi","bluetooth","controls"].includes(glass.overlay) ? 386 : glass.overlay==="notifications" ? 384 : glass.overlay==="outputs" ? 354 : 326)
        readonly property int contentHeightWanted: ["wifi","bluetooth"].includes(glass.overlay)
          ? 32 + Math.max(330, (glass.overlay==="wifi" ? wifiLoader.item?.implicitHeight : bluetoothLoader.item?.implicitHeight) ?? 446)
          : glass.overlay==="calendar" ? calendarContent.implicitHeight+36 : glass.overlay==="controls" ? quickCenter.implicitHeight+32 : glass.overlay==="notifications" ? Math.max(295,148+glass.noticeHistory.length*79) : 345
        implicitHeight: Layout.fit(contentHeightWanted,Layout.height(screen),margins.top,Layout.inset(screen))
        WlrLayershell.namespace: "vesper-glass"
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        Shortcut { sequence: "Escape"; enabled: panel.visible; onActivated: glass.overlay = "" }
        Frost { anchors.fill: parent; deep: true; radius: 23 }
        HyprlandFocusGrab { active: panel.visible; windows: [panel, bar]; onCleared: if (panel.visible) glass.overlay = "" }
        Flickable {
          id: controlViewport
          anchors.fill: parent; anchors.margins: 16
          visible: glass.overlay === "controls"
          clip: true; contentWidth: width; contentHeight: quickCenter.implicitHeight
          // Keep wheel and touchpad scrolling when the panel does not fit, without a visible rail.
          interactive: contentHeight > height + 1
          boundsBehavior: Flickable.StopAtBounds
          Column {
          id: quickCenter
          width: controlViewport.width
          spacing: 10
          Accessible.name: "Пункт управления"
          component QuickTile: QQC.AbstractButton {
            id: qt
            required property string mark
            required property string title
            property string detail: ""
            property bool selected: false
            property bool toggleTile: false
            width: (quickCenter.width - 8)/2; height: 54
            hoverEnabled: true
            Accessible.name: title + (detail ? ", " + detail : "")
            Accessible.role: toggleTile ? Accessible.CheckBox : Accessible.Button
            Accessible.checkable: toggleTile
            Accessible.checked: toggleTile && selected
            background: Rectangle {
              radius: 11
              color: qt.down ? glass.accentTint(.32) : qt.hovered || qt.activeFocus ? glass.accentTint(.23) : qt.selected ? glass.accentTint(.14) : "#10ffffff"
            }
            Glyph { x: 10; width: 17; height: 17; anchors.verticalCenter: parent.verticalCenter; mark: qt.mark }
            Column {
              anchors { left: parent.left; leftMargin: 34; right: parent.right; rightMargin: qt.toggleTile ? 34 : 24; verticalCenter: parent.verticalCenter }
              spacing: 1
              Label { text: qt.title; width: parent.width; elide: Text.ElideRight; font.weight: Font.DemiBold }
              Label { visible:!!qt.detail; text:qt.detail; textFormat:Text.PlainText; width:parent.width; elide:Text.ElideRight; font.pixelSize:11; color:qt.selected ? glass.accent : "#c4c6ca" }
            }
            Label { visible:!qt.toggleTile; anchors.right:parent.right; anchors.rightMargin:10; height:parent.height; text:"›"; color:glass.accent; font.pixelSize:17 }
            Rectangle {
              visible:qt.toggleTile
              anchors.right:parent.right; anchors.rightMargin:7; anchors.verticalCenter:parent.verticalCenter
              width:25; height:15; radius:8; color:qt.selected ? glass.accentSolid : "#424248"; border.color:glass.accentTint(qt.selected ? .6 : .18); border.width:1
              opacity:qt.enabled ? 1 : .45
              Rectangle {
                x:qt.selected ? 12 : 2; width:11; height:11; radius:6; color:"#f2f6fb"; anchors.verticalCenter:parent.verticalCenter
                Behavior on x { NumberAnimation { duration:glass.motionDuration(110); easing.type:Easing.OutCubic } }
              }
            }
          }
          component QuickRule: Rectangle { width: quickCenter.width; height: 1; color: "#1fffffff" }
          Row {
            spacing: 8
            QuickTile {
              mark: "wifi"; title: "Wi-Fi"; selected: Networking.wifiEnabled
              detail: glass.wifi?.networks.values.find(n=>n.connected)?.name || ""
              onClicked: glass.toggle("wifi")
            }
            QuickTile { mark: "moon"; title: "Не беспокоить"; toggleTile:true; selected: glass.focusMode; onClicked: glass.focusMode = !glass.focusMode }
          }
          Row {
            spacing: 8
            QuickTile {
              mark:"bluetooth"; title:"Bluetooth"; selected:!!glass.btAdapter?.enabled
              detail:glass.btAdapter?.devices.values.find(device=>device.connected)?.name || ""
              onClicked: glass.toggle("bluetooth")
            }
            QuickTile {
              mark:"plane"; title:"Режим полёта"; selected:glass.airplaneMode
              enabled:!glass.airplaneBusy; toggleTile:true
              detail:glass.airplaneBusy ? "Переключение…" : glass.airplaneMode && (Networking.wifiEnabled || glass.btAdapter?.enabled) ? "Радио включено" : ""
              onClicked:{ glass.radioError=""; glass.airplaneBusy=true; airplaneToggle.running=true; }
            }
          }
          Label { visible:!!glass.radioError; width:parent.width; text:glass.radioError; color:"#ffb8ad"; font.pixelSize:11; elide:Text.ElideRight }
          QuickRule {}
          Row {
            width: parent.width; height: 30; spacing: 9
            Item { width:25; height:parent.height; Glyph { mark:"sun"; width:17; height:17; anchors.centerIn:parent } }
            SliderLine {
              id: qLight
              width: parent.width - 76; height: parent.height
              from: .05; enabled: glass.light >= 0
              value: glass.light >= 0 ? Math.min(1,glass.light/100) : .05
              Accessible.name: "Яркость"
              onMoved: { glass.light = Math.round(value*100); qCommit.restart(); }
              onPressedChanged: if (!pressed && qCommit.running) { qCommit.stop(); qCommit.commit(); }
              Timer { id: qCommit; interval: 70; function commit() { glass.go(["vesper-brightness","set", String(Math.round(qLight.value*100))]); } onTriggered: commit() }
            }
            Label { text: qLight.enabled ? Math.round(qLight.value*100)+"%" : "—"; height: parent.height; font.pixelSize: 11; color: "#d8dce0" }
          }
          Row {
            width: parent.width; height: 28; spacing: 9
            IconButton { mark:"volume"; width:25; height:parent.height; hint:"Выбрать устройство вывода"; opacity:glass.audio?.muted ? .55 : 1; onClicked:glass.toggle("outputs") }
            SliderLine {
              id: qVolume
              width: parent.width - 76; height: parent.height
              enabled: !!glass.audio; value: glass.audio ? Math.min(1,glass.audio.volume) : 0
              Accessible.name: "Громкость"
              onMoved: if (glass.audio) { glass.audio.volume = value; if (value > 0) glass.audio.muted = false; }
            }
            Label { text: !qVolume.enabled ? "—" : glass.audio?.muted ? "Тихо" : Math.round(qVolume.value*100)+"%"; height: parent.height; font.pixelSize: 11; color: "#d8dce0" }
          }
          QuickRule {}
          Rectangle {
            width: parent.width; height: 52; radius: 10; color: "#14ffffff"
            Glyph { x: 10; mark: "music"; width: 20; height: 20; anchors.verticalCenter: parent.verticalCenter; visible: nowCover.status !== Image.Ready }
            ClippingRectangle {
              x: 8; width: 36; height: 36; radius: 7; color: "transparent"; anchors.verticalCenter: parent.verticalCenter
              Image { id: nowCover; anchors.fill: parent; asynchronous: true; source: glass.overlay==="controls" ? glass.media?.trackArtUrl || "" : ""; sourceSize: Qt.size(76,76); cache:false; fillMode: Image.PreserveAspectCrop }
            }
            Column {
              x: 51; width: parent.width - 162; spacing: 1; anchors.verticalCenter: parent.verticalCenter
              Label { text: glass.media?.trackTitle || "Нет воспроизведения"; width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; font.weight: Font.DemiBold }
              Label { text: glass.media?.trackArtist || glass.media?.identity || "Источники появятся здесь"; width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; font.pixelSize: 10; color: "#c5c7cb" }
            }
            Row {
              anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
              Pill { text: "‹‹"; width: 31; height: 33; Accessible.name: "Предыдущий трек"; enabled: !!glass.media?.canGoPrevious; onClicked: glass.media?.previous() }
              Pill { text: glass.media?.playbackState === MprisPlaybackState.Playing ? "Ⅱ" : "▶"; width: 31; height: 33; Accessible.name: "Воспроизвести или поставить на паузу"; enabled: !!glass.media?.canTogglePlaying; onClicked: glass.media?.togglePlaying() }
              Pill { text: "››"; width: 31; height: 33; Accessible.name: "Следующий трек"; enabled: !!glass.media?.canGoNext; onClicked: glass.media?.next() }
            }
          }
        }

        }
        Column {
          visible:glass.overlay==="outputs"
          anchors.fill:parent; anchors.margins:16
          spacing:9
          Item {
            width:parent.width; height:44
            Pill {
              text:"‹"; textSize:22; width:29; height:34; anchors.verticalCenter:parent.verticalCenter
              Accessible.name:"Назад в Пункт управления"; onClicked:glass.toggle("controls")
            }
            Column {
              x:39; anchors.verticalCenter:parent.verticalCenter
              Label { text:"Вывод звука"; height:23; font.pixelSize:20; font.weight:Font.DemiBold }
              Label { text:"Выбери устройство"; height:17; font.pixelSize:11; color:glass.muted }
            }
          }
          Rectangle { width:parent.width; height:1; color:"#26dfe7ef" }
          ListView {
            id: outputList
            width:parent.width; height:Math.max(50,parent.height-100); clip:true; spacing:2
            model:glass.outputs
            QQC.ScrollBar.vertical:GlassScrollBar { policy:QQC.ScrollBar.AsNeeded }
            delegate:QQC.AbstractButton {
              id: outputRow
              required property var modelData
              readonly property bool activeOutput:glass.sink?.id===modelData.id
              width:outputList.width-6; height:42; hoverEnabled:true
              Accessible.name:glass.outputName(modelData)+(activeOutput ? ", активный выход" : "")
              background:Rectangle { radius:9; color:outputRow.activeOutput ? glass.accentTint(.16) : outputRow.hovered || outputRow.activeFocus ? glass.accentTint(.18) : "transparent" }
              Glyph { x:9; anchors.verticalCenter:parent.verticalCenter; width:16; height:16; mark:outputRow.modelData.name?.startsWith("bluez_output.") ? "bluetooth" : "volume" }
              Label { x:35; height:parent.height; width:parent.width-66; text:glass.outputName(outputRow.modelData); elide:Text.ElideRight; textFormat:Text.PlainText; font.weight:outputRow.activeOutput ? Font.DemiBold : Font.Normal }
              Label { anchors.right:parent.right; anchors.rightMargin:10; height:parent.height; text:outputRow.activeOutput ?"✓":""; color:glass.accent }
              onClicked:if (!activeOutput) Pipewire.preferredDefaultAudioSink=modelData;
            }
            Label { anchors.centerIn:parent; visible:outputList.count===0; color:glass.muted; text:"Устройства вывода не найдены" }
          }
          Item {
            width:parent.width; height:29
            Label { height:parent.height; text:"Звук"; color:glass.muted }
            Pill {
              anchors.right:parent.right; anchors.verticalCenter:parent.verticalCenter
              toggleStyle:true; chosen:!!glass.audio && !glass.audio.muted
              enabled:!!glass.audio; Accessible.name:"Звук"
              onClicked:if (glass.audio) glass.audio.muted=!glass.audio.muted;
            }
          }
        }

        Loader {
          id: wifiLoader
          active: visible || glass.wifiActionBusy
          visible: glass.overlay === "wifi"
          anchors { fill: parent; margins: 16 }
          sourceComponent: WifiPanel {
            typeface: glass.typeface
            maximumPanelHeight: Math.max(220, Layout.height(panel.screen) - panel.margins.top - 56)
            accent: glass.accent
            muted: glass.muted
            textColor: glass.ink
            id: wifiPanel
            active: wifiLoader.visible
            onBusyChanged: glass.wifiActionBusy = busy && pending !== "rescan"
            airplane: glass.airplaneMode || glass.airplaneBusy
            onBack: glass.toggle("controls")
          }
        }

        Loader {
          id: bluetoothLoader
          active: glass.overlay === "bluetooth"
          anchors { fill: parent; margins: 16 }
          sourceComponent: BluetoothPanel {
            fontFamily: glass.typeface
            accent: glass.accent
            muted: glass.muted
            textColor: glass.ink
            active: bluetoothLoader.active
            airplane: glass.airplaneMode || glass.airplaneBusy
            onBack: glass.toggle("controls")
          }
        }

        Flickable {
          id: calendarViewport
          anchors.fill: parent; anchors.margins: 18
          visible: glass.overlay === "calendar"
          clip: true; contentWidth: width; contentHeight: calendarContent.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          QQC.ScrollBar.vertical: GlassScrollBar { policy: QQC.ScrollBar.AsNeeded }
          Column {
          id: calendarContent
          width: calendarViewport.width - (calendarViewport.contentHeight > calendarViewport.height ? 8 : 0)
          spacing: 7

          readonly property var locale: Qt.locale("ru_RU")
          property date focusedDate: clock.date
          property date selectedDate: clock.date

          function dateInMonth(offset: int): void {
            const d = focusedDate;
            focusedDate = new Date(d.getFullYear(), d.getMonth() + offset, 1, 12);
          }
          function sameDate(first: date, second: date): bool {
            return first.getFullYear() === second.getFullYear()
              && first.getMonth() === second.getMonth()
              && first.getDate() === second.getDate();
          }
          function upperFirst(value: string): string {
            return value.charAt(0).toUpperCase() + value.slice(1);
          }

          Row {
            width: parent.width
            height: 61
            spacing: 11
            Label {
              text: calendarContent.selectedDate.getDate()
              height: parent.height
              font.pixelSize: 53
              font.weight: Font.Light
              color: glass.ink
            }
            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: 1
              Label {
                text: calendarContent.upperFirst(calendarContent.selectedDate.toLocaleDateString(calendarContent.locale, "dddd"))
                color: glass.ink
                font.pixelSize: 18
                font.weight: Font.DemiBold
              }
              Label {
                text: calendarContent.selectedDate.toLocaleDateString(calendarContent.locale, "d MMMM yyyy")
                color: glass.accent
                font.pixelSize: 12
              }
            }
          }
          Rectangle { width: parent.width; height: 1; color: glass.accentTint(.23) }

          Row {
            width: parent.width
            spacing: 2
            height: 29
            Label {
              text: ["Январь","Февраль","Март","Апрель","Май","Июнь","Июль","Август","Сентябрь","Октябрь","Ноябрь","Декабрь"][calendarContent.focusedDate.getMonth()] + " " + calendarContent.focusedDate.getFullYear()
              width: parent.width - 68
              height: parent.height
              font.pixelSize: 17
              font.weight: Font.DemiBold
              color: glass.ink
            }
            Pill { text: "‹"; textSize: 22; width: 31; height: 29; Accessible.name: "Предыдущий месяц"; onClicked: calendarContent.dateInMonth(-1) }
            Pill { text: "›"; textSize: 22; width: 31; height: 29; Accessible.name: "Следующий месяц"; onClicked: calendarContent.dateInMonth(1) }
          }

          Grid {
            id: calendarGrid
            width: parent.width
            columns: 7
            columnSpacing: 0
            rowSpacing: 1
            readonly property date base: calendarContent.focusedDate
            readonly property int offset: (new Date(base.getFullYear(), base.getMonth(), 1, 12).getDay() + 6) % 7
            readonly property int days: new Date(base.getFullYear(), base.getMonth() + 1, 0, 12).getDate()

            Repeater {
              model: ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
              Label {
                required property string modelData
                text: modelData
                width: calendarGrid.width / 7
                height: 20
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 11
                font.weight: Font.Medium
                color: glass.accent
              }
            }
            Repeater {
              model: 42
              QQC.AbstractButton {
                id: dateButton
                required property int index
                readonly property int day: index + 1 - calendarGrid.offset
                readonly property bool inMonth: day > 0 && day <= calendarGrid.days
                readonly property date value: new Date(calendarGrid.base.getFullYear(), calendarGrid.base.getMonth(), day, 12)
                readonly property bool selected: inMonth && calendarContent.sameDate(value, calendarContent.selectedDate)
                readonly property bool today: inMonth && calendarContent.sameDate(value, clock.date)
                width: calendarGrid.width / 7
                height: 29
                enabled: inMonth
                hoverEnabled: true
                Accessible.name: inMonth ? value.toLocaleDateString(calendarContent.locale, "d MMMM yyyy") : ""
                onClicked: calendarContent.selectedDate = value
                background: Item {
                  Rectangle {
                    anchors.centerIn: parent
                    width: 29; height: 27; radius: 13
                    color: dateButton.selected ? glass.accent : (dateButton.hovered || dateButton.activeFocus) ? glass.accentTint(.21) : "transparent"
                    border.width: (!dateButton.selected && (dateButton.today || dateButton.activeFocus)) ? 1 : 0
                    border.color: glass.accent
                  }
                }
                contentItem: Label {
                  text: dateButton.inMonth ? String(dateButton.day) : ""
                  horizontalAlignment: Text.AlignHCenter
                  color: dateButton.selected ? "#171922" : "#f1f7fc"
                  font.weight: dateButton.selected || dateButton.today ? Font.Bold : Font.Normal
                }
              }
            }
          }

          Row {
            width: parent.width
            height: 25
            Label {
              text: glass.osName.toLocaleUpperCase()
              Accessible.name: glass.osPrettyName
              textFormat: Text.PlainText; elide: Text.ElideRight
              width: parent.width - 82
              height: parent.height
              font.pixelSize: 9
              font.letterSpacing: 2
              color: glass.accent
            }
            Pill {
              text: "Сегодня"
              fg: glass.accent
              width: 82
              height: 25
              onClicked: {
                calendarContent.selectedDate = clock.date;
                calendarContent.focusedDate = clock.date;
              }
            }
          }
        }

        }
        Item {
          visible: glass.overlay === "notifications"
          anchors.fill: parent; anchors.margins: 16
          Accessible.name: "Уведомления"
          Label { id: noticeHeading; text: "Уведомления"; font.pixelSize: 21; font.weight: Font.DemiBold; height: 29 }
          Label { y: 30; text: "Текущий сеанс"; color: "#c5cbd0"; font.pixelSize: 11 }
          Pill {
            anchors { top: parent.top; right: parent.right }
            text: "Очистить"; height: 30; enabled: noticeList.count > 0
            onClicked: {
              glass.noticeHistory = [];
              Array.from(ccToasts.alerts).forEach(n => n?.dismiss());
            }
          }
          Rectangle { y: 51; width: parent.width; height: 1; color: "#28ffffff" }
          ListView {
            id: noticeList
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 57; bottom: parent.bottom; bottomMargin: 2 }
            spacing: 1; clip: true
            model: glass.noticeHistory
            QQC.ScrollBar.vertical: GlassScrollBar { policy: QQC.ScrollBar.AsNeeded }
            delegate: NoticeRow {
              id: row
              required property var modelData
              width: noticeList.width - 6
              record: modelData
              live: ccToasts.alerts.find(n => n?.id === row.modelData.noticeId) || null
              onCloseRequested: {
                const activeNotice = row.live;
                glass.noticeHistory = glass.noticeHistory.filter(r => r.noticeId !== row.modelData.noticeId);
                activeNotice?.dismiss();
              }
              Rectangle { anchors.bottom: parent.bottom; x: 40; width: parent.width - 56; height: 1; color: "#18ffffff" }
            }
            Column {
              anchors.centerIn: parent; spacing: 8; visible: noticeList.count === 0
              Glyph { anchors.horizontalCenter: parent.horizontalCenter; mark: "bell"; width: 27; height: 27; opacity: .72 }
              Label { text: "Нет уведомлений"; anchors.horizontalCenter: parent.horizontalCenter; font.pixelSize: 15; font.weight: Font.DemiBold }
              Label { text: "Новые сообщения появятся здесь"; color: "#c5cbd0"; font.pixelSize: 12 }
            }
          }
        }

      }
    }
    LazyLoader {
      active: glass.overlay==="shortcuts"
      PanelWindow {
        id: shortcutsPanel
        screen: glass.activeOutput
        anchors { top: true; left: true; right: true; bottom: true }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        visible: glass.overlay === "shortcuts"
        WlrLayershell.namespace: "vesper-overlay"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        HyprlandFocusGrab { active: shortcutsPanel.visible; windows: [shortcutsPanel]; onCleared: if (shortcutsPanel.visible) glass.overlay="" }
        Shortcut { sequence: "Escape"; enabled: shortcutsPanel.visible; onActivated: glass.overlay="" }
        property var binds: []
        property bool failed: false
        readonly property var names: ({
          LEFT:"←", RIGHT:"→", UP:"↑", DOWN:"↓", TAB:"Tab", RETURN:"Enter", SPACE:"Пробел",
          PRINT:"Print Screen", SLASH:"/", "CODE:61":"/",
          MOUSE_UP:"Прокрутка ↑", MOUSE_DOWN:"Прокрутка ↓",
          "MOUSE:272":"ЛКМ + перетаскивание", "MOUSE:273":"ПКМ + перетаскивание",
          XF86AUDIORAISEVOLUME:"Громкость +", XF86AUDIOLOWERVOLUME:"Громкость −",
          XF86AUDIOMUTE:"Звук вкл./выкл.", XF86AUDIOMICMUTE:"Микрофон вкл./выкл.",
          XF86MONBRIGHTNESSUP:"Яркость +", XF86MONBRIGHTNESSDOWN:"Яркость −",
          XF86AUDIOPLAY:"Play", XF86AUDIOPAUSE:"Pause",
          XF86AUDIONEXT:"Следующий трек", XF86AUDIOPREV:"Предыдущий трек"
        })
        readonly property var actions: ({
          "64:RETURN":["Система","Открыть терминал"], "64:E":["Система","Открыть Dolphin"],
          "64:L":["Система","Заблокировать сеанс"], "64:M":["Система","Выйти из сеанса Hyprland"],
          "64:I":["Система","Пункт управления"], "64:CODE:61":["Система","Открыть или закрыть эту справку"],
          "64:SPACE":["Система","Поиск"], "64:R":["Система","Поиск"],
          "64:SUPER_L":["Система","Поиск (нажать и отпустить)"],
          "64:SUPER_R":["Система","Поиск (нажать и отпустить)"],
          "72:D":["Система","Закрепить или скрывать док"], "72:W":["Система","Выбрать обои"],
          "64:Q":["Окна","Закрыть активное окно"], "64:V":["Окна","Плавающее окно / тайлинг"],
          "64:P":["Окна","Псевдотайлинг окна"], "64:J":["Окна","Сменить направление разбиения тайлинга"],
          "8:TAB":["Окна","Alt+Tab: следующее окно"], "9:TAB":["Окна","Alt+Tab: предыдущее окно"],
          "64:LEFT":["Окна","Фокус влево"], "64:RIGHT":["Окна","Фокус вправо"],
          "64:UP":["Окна","Фокус вверх"], "64:DOWN":["Окна","Фокус вниз"],
          "64:MOUSE:272":["Окна","Переместить окно"], "64:MOUSE:273":["Окна","Изменить размер окна"],
          "64:S":["Рабочие столы","Показать или скрыть отдельный стол"],
          "65:S":["Рабочие столы","Перенести окно на отдельный стол"],
          "64:MOUSE_UP":["Рабочие столы","Предыдущий стол"], "64:MOUSE_DOWN":["Рабочие столы","Следующий стол"],
          "0:PRINT":["Скриншоты","Меню снимка экрана"],
          "1:PRINT":["Скриншоты","Снять выбранную область"],
          "4:PRINT":["Скриншоты","Снять весь экран"],
          "8:PRINT":["Скриншоты","Выбрать окно для снимка"],
          "0:XF86AUDIORAISEVOLUME":["Мультимедиа","Увеличить громкость"],
          "0:XF86AUDIOLOWERVOLUME":["Мультимедиа","Уменьшить громкость"],
          "0:XF86AUDIOMUTE":["Мультимедиа","Выключить или включить звук"],
          "0:XF86AUDIOMICMUTE":["Мультимедиа","Выключить или включить микрофон"],
          "0:XF86MONBRIGHTNESSUP":["Мультимедиа","Увеличить яркость"],
          "0:XF86MONBRIGHTNESSDOWN":["Мультимедиа","Уменьшить яркость"],
          "0:XF86AUDIOPLAY":["Мультимедиа","Воспроизвести или поставить на паузу"],
          "0:XF86AUDIOPAUSE":["Мультимедиа","Воспроизвести или поставить на паузу"],
          "0:XF86AUDIONEXT":["Мультимедиа","Следующий трек"], "0:XF86AUDIOPREV":["Мультимедиа","Предыдущий трек"]
        })
        readonly property var sections: ["Система","Окна","Рабочие столы","Скриншоты","Мультимедиа","Тачпад и раскладка","В меню приложений","Другие"]
        readonly property var hotkeys: {
          const rows=[], seen=new Set(), numbers={64:[],65:[]};
          for (const b of binds) {
            const key=(b.key || (b.keycode ? "code:"+b.keycode : "")).toUpperCase();
            if (!key || b.submap || /^ALT_[LR]$/.test(key)) continue;
            if (/^[0-9]$/.test(key) && [64,65].includes(b.modmask)) { numbers[b.modmask].push(key); continue; }
            const mod=[[64,"SUPER"],[8,"Alt"],[1,"Shift"],[4,"Ctrl"],[2,"Caps"],[16,"Mod2"],[32,"Mod3"],[128,"Mod5"]].filter(m=>b.modmask&m[0]).map(m=>m[1]);
            const lone=key==="SUPER_L" || key==="SUPER_R";
            const caption=lone ? "SUPER" : mod.concat([names[key] || key]).join(" + ");
            if (seen.has(caption)) continue;
            seen.add(caption);
            const owned={"Vesper: terminal":["Система","Открыть терминал"],"Vesper: close":["Окна","Закрыть активное окно"],"Vesper: search":["Система","Поиск"]};
            const act=owned[b.description] || actions[b.modmask+":"+key];
            rows.push({key:caption, group:act?.[0] || "Другие", label:act?.[1] || b.description || (b.dispatcher.startsWith("HL.") ? "Пользовательское действие" : b.dispatcher)});
          }
          for (const m of [64,65]) {
            const digits=[...new Set(numbers[m])].sort();
            if (digits.length) rows.push({key:(m===64 ? "SUPER + " : "SUPER + Shift + ")+(digits.length===10 ? "1…9, 0" : digits.join(", ")), group:"Рабочие столы", label:m===64 ? "Перейти на стол (0 — десятый)" : "Перенести окно на стол"});
          }
          const add=(group,key,label)=>rows.push({group:group,key:key,label:label});
          add("Окна","Отпустить Alt","Alt+Tab: перейти к выбранному окну");
          add("Окна","Esc","Alt+Tab: отменить переключение");
          add("Тачпад и раскладка","Caps Lock","Переключить RU / EN");
          if (glass.desktopPrefs.gestures==="on") add("Тачпад и раскладка","3 пальца ↑ / ↓","Открыть / закрыть поиск");
          add("Тачпад и раскладка","3 пальца ← / →","Соседний рабочий стол");
          add("В меню приложений","↑ ↓ ← →","Перемещение по сетке (← и → при пустом поиске)");
          add("В меню приложений","Ctrl + Alt + ← / →","По сетке во время поиска");
          add("В меню приложений","Page Up / Page Down","Предыдущая / следующая страница");
          add("В меню приложений","Enter","Открыть выбранное");
          add("В меню приложений","Ctrl + Enter","Закрепить в доке");
          add("В меню приложений","Shift + F10","Контекстное меню приложения");
          add("В меню приложений","Esc","Назад или закрыть");
          return rows;
        }
        readonly property var filtered: {
          const q=shortcutSearch.text.trim().toLowerCase();
          const result=[];
          for (const g of sections) {
            const matching=hotkeys.filter(r=>r.group===g && (!q || (r.key+" "+r.label+" "+r.group).toLowerCase().includes(q)));
            if (matching.length) result.push({header:true,label:g},...matching);
          }
          return result;
        }
        onVisibleChanged: {
          if (visible) {
            shortcutSearch.clear();
            failed=false;
            if (!shortcutRead.running) shortcutRead.running=true;
            Qt.callLater(()=>{ if (shortcutsPanel.visible) shortcutSearch.forceActiveFocus(); });
          }
        }
        Process {
          id: shortcutRead
          command: ["hyprctl","-j","binds"]
          stdout: StdioCollector { onStreamFinished: {
            try { const data=JSON.parse(text); if (!Array.isArray(data)) throw Error("not a list"); shortcutsPanel.binds=data; }
            catch(e) { shortcutsPanel.failed=true; }
          }}
        }
        MouseArea { anchors.fill: parent; onClicked: glass.overlay="" }
        Rectangle { anchors.fill: parent; color: "#38070910"; visible: shortcutsPanel.visible }
        Item {
          id: shortcutCard
          anchors.centerIn: parent
          width: Layout.fit(Layout.choose(shortcutsPanel.screen,700,750,900),parent.width,18,18)
          height: Layout.fit(Layout.choose(shortcutsPanel.screen,615,660,780),parent.height,20,20)
          MouseArea { anchors.fill: parent }
          Frost { anchors.fill: parent; deep: true; radius: 24 }
          Label { x: 23; y: 17; text: "Горячие клавиши"; font.pixelSize: 26; font.weight: Font.DemiBold }
          Label { x: 24; y: 52; text: "Vesper · действующие сочетания и жесты"; font.pixelSize: 12; color: glass.muted }
          Pill { anchors.right: parent.right; anchors.rightMargin: 22; y: 23; text:"Закрыть  Esc"; onClicked: glass.overlay="" }
          Rectangle {
            id: searchBox
            x: 22; y: 80; width: parent.width-44; height: 39; radius: 10
            color:"#242429"; border.color:glass.accentTint(.36); border.width:1
            Glyph { mark:"search"; x:12; anchors.verticalCenter:parent.verticalCenter; width:16; height:16; opacity:.85 }
            QQC.TextField {
              selectionColor:glass.accentSolid; selectedTextColor:glass.ink
              id: shortcutSearch
              anchors { fill: parent; leftMargin: 36; rightMargin:10 }
              padding: 0; background: null; color:glass.ink; placeholderText:"Найти действие или клавишу"
              placeholderTextColor:"#b7bdc8"; font.family:glass.typeface; font.pixelSize:14
              Keys.onPressed: e=>{ if (e.key===Qt.Key_Escape) {glass.overlay="";e.accepted=true;} }
            }
          }
          Label { x:24; y:130; text:"Не удалось прочитать системные сочетания"; color:"#e9bd89"; visible:shortcutsPanel.failed }
          ListView {
            id: shortcutList
            x:22; width:parent.width-44; y:shortcutsPanel.failed ? 153 : 130; height:parent.height-y-17
            clip:true; spacing:2; model:shortcutsPanel.filtered
            QQC.ScrollBar.vertical: GlassScrollBar { policy: QQC.ScrollBar.AsNeeded }
            delegate: Item {
              required property var modelData
              width:shortcutList.width-9; height:modelData.header ? 30 : 35
              Rectangle { anchors.fill:parent; radius:7; color:"#1bffffff"; visible:!parent.modelData.header }
              Label { x:8; height:parent.height; width:parent.width*.53-12; elide:Text.ElideRight; textFormat:Text.PlainText
                text:parent.modelData.label; color:parent.modelData.header ? glass.accent : glass.ink; font.weight:parent.modelData.header ? Font.DemiBold : Font.Normal }
              Label { anchors.right:parent.right; anchors.rightMargin:10; height:parent.height; width:parent.width*.46; horizontalAlignment:Text.AlignRight; elide:Text.ElideRight
                text:parent.modelData.key || ""; visible:!parent.modelData.header; color:glass.accent; font.weight:Font.DemiBold }
            }
          }
          Label { anchors.centerIn:parent; text:"Ничего не найдено"; color:glass.muted; visible:shortcutList.count===0 }
        }
      }
    }
    PanelWindow {
      id: levelOsd
      visible:false
      property string kind:"volume"
      property int amount:0
      property bool muted:false
      screen:glass.activeOutput
      color:"transparent"
      anchors { bottom:true }
      margins { bottom:Layout.choose(screen,72,94,105) }
      implicitWidth:Layout.panelWidth(screen,242); implicitHeight:47
      exclusionMode:ExclusionMode.Ignore
      mask:Region {}
      WlrLayershell.namespace:"vesper-overlay"
      WlrLayershell.layer:WlrLayer.Overlay
      WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
      Frost { anchors.fill:parent; radius:14; deep:true; color:"#e125252b" }
      Glyph { x:14; width:17; height:17; anchors.verticalCenter:parent.verticalCenter; mark:levelOsd.kind==="brightness" ? "sun" : "volume"; opacity:levelOsd.muted ? .55 : 1 }
      Rectangle {
        visible:levelOsd.muted && levelOsd.kind==="volume"
        x:14; width:18; height:1.5; anchors.verticalCenter:parent.verticalCenter; rotation:-45; color:"#f8eef0"
      }
      Rectangle {
        x:43; width:Math.max(36,parent.width-110); height:6; radius:3
        anchors.verticalCenter:parent.verticalCenter
        color:"#4e4e53"
        Rectangle {
          height:parent.height; width:parent.width*(levelOsd.muted ? 0 : Math.min(1,levelOsd.amount/100)); radius:3; color:glass.accent
          Behavior on width { NumberAnimation { duration:glass.motionDuration(105); easing.type:Easing.OutCubic } }
        }
      }
      Label {
        anchors.right:parent.right; anchors.rightMargin:13; height:parent.height
        text:levelOsd.muted ? "Тихо" : levelOsd.amount+"%"
        font.pixelSize:13; font.weight:Font.DemiBold
      }
    }

    function takeScreenshot(mode, target) {
      if (mode === "window" && !/^0x[0-9a-f]+$/i.test(target || "")) return;
      if (mode === "region" && !/^-?\d+,-?\d+ \d+x\d+$/.test(target || "")) return;
      glass.overlay = "";
      const argv = ["vesper-screenshot", mode];
      if (target) argv.push(target);
      Quickshell.execDetached(argv);
    }
    LazyLoader {
      active: glass.overlay === "capture" || glass.overlay === "captureWindow"
      PanelWindow {
        id: captureMenu
        screen: glass.activeOutput
        Item {
          id:captureMenuReveal
          width:0; height:0
          property string token:captureMenu.visible ? glass.overlay : "" 
          property real level:1
          readonly property bool running:captureMenuRevealAnimation.running
          readonly property int duration:glass.motionDuration(155)
          NumberAnimation { id:captureMenuRevealAnimation; target:captureMenuReveal; property:"level"; from:0.52; to:1; duration:captureMenuReveal.duration; easing.type:Easing.OutCubic }
          onTokenChanged: { captureMenuRevealAnimation.stop(); if (token) captureMenuRevealAnimation.start(); else level=1; }
        }
        Binding { target:captureMenu.contentItem; property:"opacity"; value:captureMenuReveal.level }
        visible: glass.overlay === "capture" || glass.overlay === "captureWindow"
        color: "transparent"
        anchors.top: true; margins.top: Layout.popupTop(screen,bar.implicitHeight,.08,104)
        implicitWidth: Layout.panelWidth(screen,458)
        implicitHeight: Layout.fit(glass.overlay === "capture" ? 205 : 330,Layout.height(screen),margins.top,12)
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "vesper-overlay"
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        HyprlandFocusGrab { active: captureMenu.visible; windows: [captureMenu]; onCleared: if (captureMenu.visible) glass.overlay = "" }
        Shortcut { sequence: "Escape"; enabled: captureMenu.visible; onActivated: glass.overlay = "" }
        Frost { anchors.fill: parent; radius: 19; deep: true }
        Column {
          anchors.fill: parent; anchors.margins: 16; spacing: 6
          Item {
            width: parent.width; height: 35
            Label { text: glass.overlay === "captureWindow" ? "Выбрать окно" : "Снимок экрана"; font.pixelSize: 21; font.weight: Font.DemiBold; height: parent.height }
            Row {
              anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 4
              Pill { text: "Папка"; visible: glass.overlay === "capture"; onClicked: glass.takeScreenshot("folder","") }
              Pill {
                text: glass.overlay === "captureWindow" ? "Назад" : "Отмена"
                onClicked: glass.overlay = glass.overlay === "captureWindow" ? "capture" : ""
              }
            }
          }
          Column {
            visible: glass.overlay === "capture"; width: parent.width; spacing: 3
            Repeater {
              model: [
                {title:"Весь экран", subtitle:"Все подключённые дисплеи", icon:"work", code:"screen"},
                {title:"Окно приложения", subtitle:"Выбрать открытое окно", icon:"apps", code:"window"},
                {title:"Область экрана", subtitle:"Выделить прямоугольник мышью", icon:"search", code:"area"}
              ]
              QQC.AbstractButton {
                id: captureChoice
                required property var modelData
                width: parent.width; height: 41; hoverEnabled: true
                Accessible.name: modelData.title
                background: Rectangle { radius: 8; color: captureChoice.activeFocus || captureChoice.hovered ? glass.accentTint(.24) : "#10ffffff" }
                Glyph { x: 10; anchors.verticalCenter: parent.verticalCenter; mark: captureChoice.modelData.icon; width: 18; height: 18 }
                Column {
                  x: 38; anchors.verticalCenter: parent.verticalCenter
                  Label { text: captureChoice.modelData.title; font.weight: Font.DemiBold }
                  Label { text: captureChoice.modelData.subtitle; font.pixelSize: 11; color: glass.muted }
                }
                onClicked: {
                  if (modelData.code === "screen") glass.takeScreenshot("screen","");
                  else glass.overlay = modelData.code === "window" ? "captureWindow" : "captureArea";
                }
              }
            }
          }
          ListView {
            id: captureWindows
            visible: glass.overlay === "captureWindow"; width: parent.width; height: 251
            spacing: 4; clip: true
            model: visible ? Hyprland.toplevels.values.map(w => {
              const m = w.lastIpcObject || {};
              const raw = String(m.address || w.address || "");
              const id = raw.startsWith("0x") ? raw : "0x" + raw;
              return {id:id,title:String(m.title || w.title || m.class || "Окно"), app:String(m.class || w.wayland?.appId || ""), eligible:m.mapped !== false && !m.hidden};
            }).filter(w=>w.eligible && /^0x[0-9a-f]+$/i.test(w.id)) : []
            Label { anchors.centerIn: parent; visible: captureWindows.count === 0; text: "Нет открытых окон"; color: glass.muted }
            QQC.ScrollBar.vertical: GlassScrollBar { policy: QQC.ScrollBar.AsNeeded }
            delegate: QQC.AbstractButton {
              id: captureWindowChoice
              required property var modelData
              width: captureWindows.width - 6; height: 43; hoverEnabled: true
              Accessible.name: modelData.title
              background: Rectangle { radius: 8; color: captureWindowChoice.activeFocus || captureWindowChoice.hovered ? glass.accentTint(.24) : "#10ffffff" }
              Column {
                x: 10; width: parent.width - 20; anchors.verticalCenter: parent.verticalCenter
                Label { width: parent.width; text: captureWindowChoice.modelData.title; textFormat: Text.PlainText; elide: Text.ElideRight; font.weight: Font.DemiBold }
                Label { width: parent.width; text: captureWindowChoice.modelData.app; textFormat: Text.PlainText; elide: Text.ElideRight; font.pixelSize: 11; color: glass.muted }
              }
              onClicked: glass.takeScreenshot("window",modelData.id)
            }
          }
        }
      }
    }

    LazyLoader {
      active: glass.overlay === "captureArea"
      Variants {
        model: Quickshell.screens
        PanelWindow {
          id: captureRegion
          required property var modelData
          screen: modelData
          visible: glass.overlay === "captureArea"
          color: "transparent"
          anchors { top: true; right: true; bottom: true; left: true }
          exclusionMode: ExclusionMode.Ignore
          WlrLayershell.layer: WlrLayer.Overlay
          WlrLayershell.namespace: "vesper-capture"
          WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
          Shortcut { sequence: "Escape"; enabled: captureRegion.visible; onActivated: glass.overlay = "" }
          onVisibleChanged: if (!visible) areaMouse.selecting = false
          Item {
            id: capturePaint
            anchors.fill: parent
            readonly property real x0: areaMouse.selecting ? Math.min(areaMouse.beginX, areaMouse.endX) : 0
            readonly property real y0: areaMouse.selecting ? Math.min(areaMouse.beginY, areaMouse.endY) : 0
            readonly property real x1: areaMouse.selecting ? Math.max(areaMouse.beginX, areaMouse.endX) : 0
            readonly property real y1: areaMouse.selecting ? Math.max(areaMouse.beginY, areaMouse.endY) : 0
            Rectangle { width: parent.width; height: capturePaint.y0; color: "#70000000" }
            Rectangle { y: capturePaint.y1; width: parent.width; height: parent.height-y; color: "#70000000" }
            Rectangle { y: capturePaint.y0; width: capturePaint.x0; height: capturePaint.y1-y; color: "#70000000" }
            Rectangle { x: capturePaint.x1; y: capturePaint.y0; width: parent.width-x; height: capturePaint.y1-y; color: "#70000000" }
            Rectangle {
              visible: areaMouse.selecting; x: capturePaint.x0; y: capturePaint.y0
              width: capturePaint.x1-x; height: capturePaint.y1-y; color: "transparent"
              border.width: 1; border.color: glass.accent
            }
            Frost {
              anchors.horizontalCenter: parent.horizontalCenter; y: 58
              visible: !areaMouse.selecting; width: hint.implicitWidth + 26; height: 35; radius: 12; deep: true
              Label { id: hint; anchors.centerIn: parent; text: "Выделите область мышью · Esc — отмена" }
            }
          }
          MouseArea {
            id: areaMouse
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.CrossCursor
            property bool selecting: false
            property real beginX: 0
            property real beginY: 0
            property real endX: 0
            property real endY: 0
            function updateEnd(e) {
              endX = Math.max(0, Math.min(width,e.x));
              endY = Math.max(0, Math.min(height,e.y));
            }
            onPressed: e => {
              if (e.button === Qt.RightButton) { glass.overlay = ""; return; }
              updateEnd(e);
              beginX = endX;
              beginY = endY;
              selecting = true;
            }
            onPositionChanged: e => { if (selecting) updateEnd(e); }
            onCanceled: selecting = false
            onReleased: e => {
              if (!selecting) return;
              updateEnd(e);
              const sx = Math.round(Math.min(beginX,endX)), sy = Math.round(Math.min(beginY,endY));
              const widthPx = Math.round(Math.max(beginX,endX))-sx, heightPx = Math.round(Math.max(beginY,endY))-sy;
              selecting = false;
              if (widthPx < 4 || heightPx < 4) return;
              const mon = Hyprland.monitors.values.find(m=>m.name === captureRegion.modelData.name)?.lastIpcObject;
              const x = Math.round(mon?.x ?? captureRegion.modelData.x ?? 0) + sx;
              const y = Math.round(mon?.y ?? captureRegion.modelData.y ?? 0) + sy;
              glass.takeScreenshot("region",x + "," + y + " " + widthPx + "x" + heightPx);
            }
          }
        }
      }
    }

    LazyLoader {
      active: glass.overlay === "wallpaper" || glass.wallpaperApplying
      PanelWindow {
        id: wallpaperGlass
        screen: glass.activeOutput
        Item {
          id:wallpaperGlassReveal
          width:0; height:0
          property string token:wallpaperGlass.visible ? "wallpaper" : "" 
          property real level:1
          readonly property bool running:wallpaperGlassRevealAnimation.running
          readonly property int duration:glass.motionDuration(180)
          NumberAnimation { id:wallpaperGlassRevealAnimation; target:wallpaperGlassReveal; property:"level"; from:0.52; to:1; duration:wallpaperGlassReveal.duration; easing.type:Easing.OutCubic }
          onTokenChanged: { wallpaperGlassRevealAnimation.stop(); if (token) wallpaperGlassRevealAnimation.start(); else level=1; }
        }
        Binding { target:wallpaperGlass.contentItem; property:"opacity"; value:wallpaperGlassReveal.level }
        visible: glass.overlay === "wallpaper"
        anchors.top: true; margins.top: Layout.popupTop(screen,bar.implicitHeight,.084,116)
        implicitWidth: Layout.fit(Layout.choose(screen,700,780,956),Layout.width(screen),12,12)
        implicitHeight: Layout.fit(Layout.choose(screen,460,520,655),Layout.height(screen),margins.top,24)
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "vesper-overlay"
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        HyprlandFocusGrab { active: wallpaperGlass.visible; windows: [wallpaperGlass]; onCleared: if (wallpaperGlass.visible) glass.overlay = "" }
        Shortcut { sequence: "Escape"; enabled: wallpaperGlass.visible; onActivated: glass.overlay = "" }
        Frost { anchors.fill: parent; radius: 22; deep: true }

        readonly property url homeLocation: StandardPaths.writableLocation(StandardPaths.HomeLocation)
        readonly property url picturesLocation: StandardPaths.writableLocation(StandardPaths.PicturesLocation)
        readonly property url downloadsLocation: StandardPaths.writableLocation(StandardPaths.DownloadLocation)
        property url picked: ""
        property string pickedName: ""
        property string error: ""
        function visit(dir) {
          const d = String(dir || "");
          if (!d.startsWith("file:///")) return;
          wpFiles.folder = dir;
          wpList.currentIndex = 0;
          picked = ""; pickedName = ""; error = "";
          wpList.forceActiveFocus();
        }
        function highlight(file, name) {
          picked = file;
          pickedName = name;
          error = "";
        }
        function applyPicked() {
          const f = String(picked);
          if (!f.startsWith("file:///") || wpPreview.status !== Image.Ready || wpWrite.running) return;
          error = "";
          wpWrite.command = ["vesper-wallpaper", f];
          glass.wallpaperApplying = true;
          wpWrite.running = true;
        }
        onVisibleChanged: if (visible) {
          const current = String(glass.wallpaperMode || "");
          const idx = current.lastIndexOf("/");
          const start = current.startsWith("/") && idx>0
                      ? "file://" + current.substring(0,idx).split("/").map(encodeURIComponent).join("/")
                      : String(homeLocation);
          Qt.callLater(() => { if (visible) wallpaperGlass.visit(start); });
        }
        FolderListModel {
          id: wpFiles
          nameFilters: ["*.jpg","*.jpeg","*.png","*.webp","*.avif","*.svg","*.bmp","*.gif","*.tiff","*.tif","*.jxl","*.heif","*.heic"]
          showHidden: false; showDirs: true; showDirsFirst: true; showDotAndDotDot: false
          sortField: FolderListModel.Name; sortCaseSensitive: false; caseSensitive: false
        }
        Process {
          id: wpWrite
          onExited: (exitCode, exitStatus) => {
            if (exitCode === 0 && exitStatus === 0) { if (wallpaperGlass.visible) glass.overlay = ""; }
            else wallpaperGlass.error = "Не удалось установить изображение. Текущие обои сохранены.";
            glass.wallpaperApplying = false;
          }
        }
        Column {
          id: wpHeader
          anchors { top: parent.top; left: parent.left; right: parent.right; margins: 16 }
          spacing: 2
          Label { text: "Обои рабочего стола"; font.pixelSize: 22; font.weight: Font.DemiBold; height: 28 }
          Label { text: "Выберите локальное изображение. Изменения вступят в силу после применения."; textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; font.pixelSize: 12; color: glass.muted }
        }
        Row {
          id: wpLinks
          anchors { left: parent.left; right: parent.right; top: wpHeader.bottom; topMargin: 13; leftMargin: 16; rightMargin: 16 }
          spacing: 5; height: 27
          Pill { text: "Дом"; chosen: String(wpFiles.folder) === String(wallpaperGlass.homeLocation); onClicked: wallpaperGlass.visit(wallpaperGlass.homeLocation) }
          Pill { text: "Изображения"; enabled: !!String(wallpaperGlass.picturesLocation); chosen: String(wpFiles.folder) === String(wallpaperGlass.picturesLocation); onClicked: wallpaperGlass.visit(wallpaperGlass.picturesLocation) }
          Pill { text: "Загрузки"; enabled: !!String(wallpaperGlass.downloadsLocation); chosen: String(wpFiles.folder) === String(wallpaperGlass.downloadsLocation); onClicked: wallpaperGlass.visit(wallpaperGlass.downloadsLocation) }
          Pill { text: "↑  Выше"; enabled: !!String(wpFiles.parentFolder) && String(wpFiles.parentFolder) !== String(wpFiles.folder); onClicked: wallpaperGlass.visit(wpFiles.parentFolder) }
        }
        Label {
          id: wpPath
          anchors { left: parent.left; right: parent.right; leftMargin: 16; rightMargin: 16; top: wpLinks.bottom; topMargin: 5 }
          height: 20; font.pixelSize: 11; color: glass.muted; textFormat: Text.PlainText
          text: { try { return decodeURIComponent(String(wpFiles.folder)).replace(/^file:\/\//,""); } catch (e) { return String(wpFiles.folder); } }
          elide: Text.ElideLeft
        }
        Item {
          anchors { top: wpPath.bottom; topMargin: 8; bottom: wpFooter.top; bottomMargin: 10; left: parent.left; right: parent.right; leftMargin: 16; rightMargin: 16 }
          Rectangle {
            id: wpBrowser
            width: Math.round(parent.width*.43); height: parent.height; radius: 12; color: "#18ffffff"
            ListView {
              id: wpList
              anchors.fill: parent; anchors.margins: 5
              model: wpFiles; spacing: 2; clip: true; keyNavigationEnabled: true
              Accessible.name: "Папки и файлы изображений"
              QQC.ScrollBar.vertical: GlassScrollBar { policy: QQC.ScrollBar.AsNeeded }
              Keys.onReturnPressed: if (currentItem) currentItem.openItem(false)
              Keys.onEnterPressed: if (currentItem) currentItem.openItem(false)
              Keys.onPressed: event => { if (event.key === Qt.Key_Backspace && String(wpFiles.parentFolder)) { wallpaperGlass.visit(wpFiles.parentFolder); event.accepted = true; } }
              delegate: QQC.AbstractButton {
                id: wpEntry
                required property int index
                required property string fileName
                required property url fileUrl
                required property bool fileIsDir
                width: wpList.width - 6; height: 33; hoverEnabled: true
                Accessible.name: fileName + (fileIsDir ? ", папка" : ", изображение")
                function openItem(applyWhenSelected) {
                  if (fileIsDir) wallpaperGlass.visit(fileUrl);
                  else if (applyWhenSelected && String(wallpaperGlass.picked) === String(fileUrl)) wallpaperGlass.applyPicked();
                  else wallpaperGlass.highlight(fileUrl,fileName);
                }
                background: Rectangle {
                  radius: 7
                  color: String(wallpaperGlass.picked) === String(wpEntry.fileUrl) ? glass.accentTint(.24)
                         : wpEntry.hovered || (wpList.activeFocus && wpList.currentIndex === wpEntry.index) ? glass.accentTint(.18) : "transparent"
                }
                Glyph { x: 8; anchors.verticalCenter: parent.verticalCenter; mark: wpEntry.fileIsDir ? "files" : "sun"; width: 15; height: 15; opacity: .8 }
                Label { x: 31; width: parent.width - 37; height: parent.height; text: wpEntry.fileName; textFormat: Text.PlainText; elide: Text.ElideMiddle }
                onClicked: { wpList.currentIndex = index; wpList.forceActiveFocus(); openItem(false); }
                onDoubleClicked: if (!fileIsDir) openItem(true)
              }
              Label { anchors.centerIn: parent; text: "Нет папок или изображений"; color: glass.muted; font.pixelSize: 12; visible: wpList.count === 0 }
            }
          }
          Rectangle {
            id: wpPreviewCard
            anchors { left: wpBrowser.right; leftMargin: 10; right: parent.right; top: parent.top; bottom: parent.bottom }
            radius: 12; color: "#14ffffff"
            ClippingRectangle {
              anchors { fill: parent; margins: 8; bottomMargin: 31 }
              color: "#21000000"; radius: 8
              Image {
                id: wpPreview
                anchors.fill: parent; asynchronous: true; fillMode: Image.PreserveAspectFit
                sourceSize: Qt.size(720,520); cache:false
                source: wallpaperGlass.visible ? (String(wallpaperGlass.picked) ? wallpaperGlass.picked
                    : glass.wallpaperMode === "@external" ? ""
                    : (glass.wallpaperMode ? Qt.resolvedUrl(glass.wallpaperMode) : "")) : ""
              }
              Label {
                anchors.centerIn: parent
                visible: wpPreview.status !== Image.Ready
                text: wpPreview.status === Image.Error ? "Не удалось открыть изображение"
                      : wpPreview.status === Image.Loading ? "Открываем изображение…" : "Выберите файл слева"
                color: glass.muted; font.pixelSize: 12
              }
            }
            Label {
              x: 10; width: parent.width - 20; anchors.bottom: parent.bottom; height: 30
              font.pixelSize: 12; textFormat: Text.PlainText; elide: Text.ElideMiddle
              text: wallpaperGlass.pickedName || "Текущие обои"
            }
          }
        }
        Item {
          id: wpFooter
          anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
          height: 34
          Row {
            id: wpActions
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 5
            Pill { text: "Отмена"; height: 30; onClicked: glass.overlay = "" }
            Pill {
              text: wpWrite.running ? "Применяем…" : "Применить"; height: 30; chosen: enabled
              enabled: !!String(wallpaperGlass.picked) && wpPreview.status === Image.Ready && !wpWrite.running
              onClicked: wallpaperGlass.applyPicked()
            }
          }
          Label {
            anchors { left: parent.left; right: wpActions.left; rightMargin: 8 }
            height: parent.height; color: glass.muted; font.pixelSize: 11; elide: Text.ElideRight
            text: wallpaperGlass.error || "Enter — открыть   ·   Esc — отмена"
          }
        }
      }
    }

    LazyLoader {
      active: glass.overlay==="apps"
      PanelWindow {
        id: launcher
        screen: glass.activeOutput
        Item {
          id:launcherReveal
          width:0; height:0
          property string token:launcher.visible ? "apps" : "" 
          property real level:1
          readonly property bool running:launcherRevealAnimation.running
          readonly property int duration:glass.motionDuration(187)
          NumberAnimation { id:launcherRevealAnimation; target:launcherReveal; property:"level"; from:0.42; to:1; duration:launcherReveal.duration; easing.type:Easing.OutCubic }
          onTokenChanged: { launcherRevealAnimation.stop(); if (token) launcherRevealAnimation.start(); else level=1; }
        }
        Binding { target:launcher.contentItem; property:"opacity"; value:launcherReveal.level }
        visible: glass.overlay === "apps"
        anchors.top: true
        margins.top: Layout.popupTop(screen,bar.implicitHeight,.068,Layout.choose(screen,56,68,95))
        implicitWidth: Layout.fit(Layout.choose(screen,628,652,830),Layout.width(screen),15,15)
        readonly property int wantedRows: Math.max(1,Math.min(Layout.choose(screen,4,4,5),Math.ceil((apps?.length || 0)/columns)))
        readonly property int browseHeight: (openFolder ? 158 : 147) + wantedRows*cellHeight
        implicitHeight: Layout.fit(launcher.calculation ? 214 : launcher.searching ?
            Math.min(Layout.choose(screen,390,438,560), Math.max(191,142+46*launcher.results.length)) : browseHeight,
            Layout.height(screen),margins.top,22)
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.namespace: "vesper-search"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        HyprlandFocusGrab { active: launcher.visible; windows: [launcher,bar,dock]; onCleared: if (launcher.visible) glass.overlay = "" }
        readonly property int columns: Math.max(2, Math.min(Layout.choose(screen,6,6,8), Math.floor(grid.width / 96)))
        readonly property int cellHeight: Layout.choose(screen,82,88,96)
        readonly property int rows: Math.max(1, Math.floor(grid.height / cellHeight))
        readonly property int pageSize: columns * rows
        readonly property int pageCount: Math.max(1, Math.ceil(apps.length/pageSize))
        property int selected: 0
        property bool gridKeyboardActive: false
        property bool showHidden: false
        property var contextApp: null
        property point contextPosition: Qt.point(0,0)
        property string folderKey:""
        readonly property var openFolder: glass.appFolders.find(f=>f.key===folderKey) || null
        property var dragging:null
        property point dragPosition:Qt.point(0,0)
        property string scope:"all"
        property bool contextFolderMode:false
        property int resultIndex:0
        property string pendingQuery:""
        property string runningQuery:""
        property var fileHits:[]
        property bool partialFiles:false
        property bool filePending:false
        property bool fileFailed:false
        property bool copied:false
        readonly property string searchTerm: query.text.trim().slice(0,160)
        readonly property bool searching: searchTerm.length>0 && !showHidden && !openFolder
        readonly property var calculation: searching ? Calculator.calculate(searchTerm) : null
        readonly property var scopes: [{key:"all",label:"Всё"},{key:"app",label:"Приложения"},{key:"file",label:"Файлы"},{key:"window",label:"Окна"}]
        function wordsOf(text) {
          return String(text || "").toLocaleLowerCase().replace(/ё/g,"е").trim().split(/\s+/).filter(Boolean);
        }
        function matchWords(value) {
          const s=String(value || "").toLocaleLowerCase().replace(/ё/g,"е");
          return wordsOf(searchTerm).every(w=>s.includes(w));
        }
        readonly property var results: {
          if (!searching || calculation) return [];
          const records=[];
          if (scope==="all" || scope==="app") {
            for (const f of glass.appFolders) {
              if (matchWords(f.name) && f.members.some(id=>!!glass.appRecord(id) && !glass.isAppHidden(id)))
                records.push({kind:"folder",name:f.name,detail:"Папка приложений",item:{folder:true,key:f.key,name:f.name}});
            }
            const queryLower=wordsOf(searchTerm).join(" ");
            const rank=a=>{
              const n=wordsOf(a.name).join(" ");
              return n===queryLower ? 0 : n.startsWith(queryLower) ? 1 : n.includes(queryLower) ? 2 : 3;
            };
            const matching=apps.slice().sort((a,b)=>rank(a)-rank(b)||a.name.localeCompare(b.name,"ru"));
            for(const a of matching.slice(0,scope==="all" ? 7 : 28))
              records.push({kind:"app",name:a.name,detail:a.genericName && a.genericName!==a.name ? a.genericName : "Приложение",item:a});
          }
          if (scope==="all" || scope==="window") {
            for(const t of ToplevelManager.toplevels.values.filter(x=>x && matchWords((x.title || "")+" "+(x.appId || ""))).slice(0,10))
              records.push({kind:"window",name:t.title || t.appId || "Окно",detail:"Открытое окно",item:t});
          }
          if (scope==="all" || scope==="file") {
            for(const f of fileHits) records.push({kind:"file",name:f.name,detail:f.detail,entryType:f.kind,path:f.path});
          }
          return records;
        }
        function refreshSearch() {
          resultIndex=0;
          copied=false;
          fileDebounce.stop();
          fileHits=[];
          partialFiles=false;
          fileFailed=false;
          pendingQuery=visible && searching && !calculation && searchTerm.length>=2 &&
             (scope==="all" || scope==="file") ? searchTerm : "";
          filePending=!!pendingQuery;
          if (filePending) fileDebounce.restart();
        }
        onSearchTermChanged: Qt.callLater(launcher.refreshSearch)
        onScopeChanged: Qt.callLater(launcher.refreshSearch)
        Timer { id:fileDebounce; interval:175; onTriggered:launcher.startFiles() }
        function startFiles() {
          if (!pendingQuery || fileSearch.running || !visible) return;
          runningQuery=pendingQuery;
          fileSearch.command=[Quickshell.shellPath("find-files"),"--",runningQuery];
          fileSearch.running=true;
        }
        Process {
          id:fileSearch
          stdout:StdioCollector {
            onStreamFinished: {
              if (!launcher.visible || !launcher.pendingQuery || launcher.runningQuery!==launcher.pendingQuery) return;
              try {
                const data=JSON.parse(text);
                launcher.fileHits=Array.isArray(data.items) ? data.items.filter(f=>f && typeof f.name==="string" && typeof f.path==="string" && f.path.startsWith("/")).slice(0,10) : [];
                launcher.partialFiles=!!data.partial;
              } catch(e) { launcher.fileFailed=true; }
            }
          }
          onExited: (code, _status)=>{
            if (!launcher.pendingQuery) return;
            if (launcher.runningQuery!==launcher.pendingQuery) { if (!fileDebounce.running) fileDebounce.restart(); }
            else {
              if (code!==0) launcher.fileFailed=true;
              launcher.filePending=false;
            }
          }
        }
        function copyCalculation() {
          if (!calculation?.result) return;
          glass.go(["wl-copy","--type","text/plain;charset=utf-8","--",calculation.result]);
          copied=true;
        }
        function moveResult(delta) {
          if (!results.length) return;
          resultIndex=Math.max(0,Math.min(results.length-1,resultIndex+delta));
          resultView.positionViewAtIndex(resultIndex,ListView.Contain);
        }
        function activateResult(r) {
          if (!r) return;
          if (r.kind==="app") execute(r.item);
          else if (r.kind==="folder") { query.clear(); execute(r.item); }
          else if (r.kind==="window") { glass.overlay=""; r.item?.activate(); }
          else if (r.kind==="file" && r.path.startsWith("/")) {
            glass.overlay="";
            glass.go(r.entryType==="directory" ? ["vesper-files",r.path] : ["xdg-open",r.path]);
          }
        }
        function leaveFolder() { folderKey=""; selected=0; query.clear(); query.forceActiveFocus(); }
        function moveToFolder(app, targetKey) {
          if (!app || app.folder || !glass.appFolders.some(f=>f.key===targetKey)) return;
          glass.saveAppFolders(glass.appFolders.map(f=>{
            const members=f.members.filter(id=>id!==app.id);
            return {key:f.key,name:f.name,members:f.key===targetKey ? members.concat([app.id]) : members};
          }).filter(f=>f.members.length));
          closeContext();
          query.forceActiveFocus();
        }
        function takeOut(app) {
          if (!app || !openFolder) return;
          const previous=folderKey;
          glass.saveAppFolders(glass.appFolders.map(f=>f.key===previous ?
            {key:f.key,name:f.name,members:f.members.filter(id=>id!==app.id)} : f).filter(f=>f.members.length));
          if (!openFolder) leaveFolder();
          selected=Math.max(0,Math.min(selected,apps.length-1));
          closeContext();
          query.forceActiveFocus();
        }
        function changeFolderName(name) {
          const label=name.trim().slice(0,40) || "Папка";
          glass.saveAppFolders(glass.appFolders.map(f=>f.key===folderKey ? {key:f.key,name:label,members:f.members} : f));
        }
        function dragTo(app, p) {
          if (!app) return;
          if (openFolder) {
            const a=folderSurface.mapFromItem(launcher.contentItem,p.x,p.y);
            if ((!folderSurface.contains(a) || p.y>=footer.y) && !app.folder) {
              takeOut(app);
            }
            return;
          }
          const q=cells.mapFromItem(launcher.contentItem,p.x,p.y);
          const tile=cells.childAt(q.x,q.y);
          const target=tile?.folderTile;
          if (!target || target.id===app.id || app.folder) return;
          const prior=glass.appFolders;
          if (target.folder) {
            moveToFolder(app,target.key);
          } else {
            const count=prior.length;
            let n=count+1;
            while (prior.some(f=>f.name===(n===1 ? "Папка" : "Папка "+n))) ++n;
            glass.saveAppFolders(prior.concat([{key:Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,7),
              name:n===1 ? "Папка" : "Папка "+n,members:[target.id,app.id]}]));
          }
          selected=Math.min(selected,Math.max(0,apps.length-1));
        }
        function openContext(app, pos) {
          if (!app || app.folder) return;
          contextPosition=pos;
          contextFolderMode=false;
          contextApp=app;
        }
        function closeContext() { contextApp=null; contextFolderMode=false; }
        function visibilityAction(app) {
          if (!app) return;
          const id=app.id;
          closeContext();
          glass.setAppHidden(id,!glass.isAppHidden(id));
          selected=Math.max(0,Math.min(selected,apps.length-1));
          query.forceActiveFocus();
        }
        function toggleHidden() {
          closeContext();
          leaveFolder();
          showHidden=!showHidden;
          selected=0;
          query.clear();
          query.forceActiveFocus();
        }
        readonly property int page: Math.min(pageCount-1, Math.floor(selected/pageSize))
        readonly property var apps: {
          const ordinary=DesktopEntries.applications.values.filter(a => {
            const id=a.id.toLowerCase();
            const hay=a.name+" "+(a.genericName || "")+" "+(a.comment || "")+" "+id+(id==="org.kde.dolphin" ? " файлы папки проводник" : "");
            return !a.noDisplay && id!=="vesper-files" && !/^(xfce|org\.xfce|thunar|bulk-rename)/.test(id) &&
              glass.isAppHidden(a.id)===launcher.showHidden && matchWords(hay);
          }).sort((a,b)=>a.name.localeCompare(b.name,"ru"));
          if (openFolder && !showHidden) return ordinary.filter(a=>openFolder.members.includes(a.id));
          if (showHidden || query.text.trim()) return ordinary;
          const byId=new Map(ordinary.map(a=>[a.id,a]));
          const folders=glass.appFolders.map(f=>({folder:true,key:f.key,id:"folder:"+f.key,name:f.name,
            items:f.members.map(id=>byId.get(id)).filter(Boolean)})).filter(f=>f.items.length);
          const grouped=new Set(folders.reduce((out,f)=>out.concat(f.items.map(a=>a.id)),[]));
          return ordinary.filter(a=>!grouped.has(a.id)).concat(folders).sort((a,b)=>a.name.localeCompare(b.name,"ru"));
        }
        function move(delta) {
          if (apps.length) { gridKeyboardActive=true; selected=Math.max(0,Math.min(apps.length-1,selected+delta)); }
        }
        function showPage(p) {
          if (p>=0 && p<pageCount) { gridKeyboardActive=true; selected=p*pageSize; }
        }
        function execute(app) {
          if (!app) return;
          if (app.folder) { folderKey=app.key; selected=0; query.forceActiveFocus(); }
          else { glass.overlay=""; app.execute(); }
        }
        function pin(app) { if (app && !app.folder && !glass.isPinned(app.id)) glass.addPin(app.id); }
        onVisibleChanged: {
          closeContext(); dragging=null; folderKey="";
          if (visible) {
            showHidden=false; scope="all"; query.text=""; selected=0; gridKeyboardActive=false;
            Qt.callLater(()=>{ if (launcher.visible) query.forceActiveFocus(); });
          } else {
            pendingQuery=""; fileDebounce.stop(); fileHits=[]; filePending=false;
          }
        }
        Frost {
          anchors.fill:parent; radius:19; deep:true
          color:glass.optics ? "#ed232327" : "#f5222227"
          border.color:glass.accentTint(.28)
        }
        Rectangle {
          id: field
          anchors { left:parent.left; right:parent.right; top:parent.top; leftMargin:15; rightMargin:15; topMargin:14 }
          height:44; radius:11
          color:"#c71a1a1e"; border.color:query.activeFocus ? glass.accentTint(.48) : glass.accentTint(.22); border.width:1
          Glyph { mark:"search"; width:17; height:17; x:14; anchors.verticalCenter:parent.verticalCenter; opacity:.88 }
          QQC.TextField {
            id:query
            anchors { fill:parent; leftMargin:39; rightMargin:38 }
            background: Item {}
            leftPadding:0; rightPadding:0
            font.family:glass.typeface; font.pixelSize:17; color:glass.ink; placeholderTextColor:"#b3bac8"; selectionColor:glass.accentSolid
            placeholderText:launcher.showHidden ? "Поиск среди скрытых…" : launcher.openFolder ? "Поиск в папке…" : "Поиск по системе"
            maximumLength:160
            onTextChanged: launcher.selected=0
            Keys.onPressed: event=>{
              const k=event.key, ctrl=(event.modifiers & Qt.ControlModifier)!==0;
              if (k===Qt.Key_Escape) { if (launcher.contextApp) launcher.closeContext(); else if (launcher.openFolder) launcher.leaveFolder(); else if (launcher.showHidden) launcher.toggleHidden(); else glass.overlay=""; }
              else if (k===Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)) {
                const row=launcher.results[launcher.resultIndex];
                launcher.openContext(launcher.searching ? (row?.kind==="app" ? row.item : null) : launcher.apps[launcher.selected],
                    Qt.point(launcher.width/2-110,field.y+field.height+46));
              }
              else if (launcher.contextApp) return;
              else if (k===Qt.Key_Down) launcher.searching ? launcher.moveResult(1) : launcher.move(launcher.columns);
              else if (k===Qt.Key_Up) launcher.searching ? launcher.moveResult(-1) : launcher.move(-launcher.columns);
              else if (k===Qt.Key_Left && (!query.text || (ctrl && (event.modifiers & Qt.AltModifier)))) launcher.move(-1);
              else if (k===Qt.Key_Right && (!query.text || (ctrl && (event.modifiers & Qt.AltModifier)))) launcher.move(1);
              else if (k===Qt.Key_PageUp) launcher.searching ? launcher.moveResult(-6) : launcher.showPage(launcher.page-1);
              else if (k===Qt.Key_PageDown) launcher.searching ? launcher.moveResult(6) : launcher.showPage(launcher.page+1);
              else if (ctrl && (k===Qt.Key_Return || k===Qt.Key_Enter) && !launcher.searching) launcher.pin(launcher.apps[launcher.selected]);
              else return;
              event.accepted=true;
            }
            onAccepted: if (!launcher.contextApp) {
              if (launcher.calculation) launcher.copyCalculation();
              else if (launcher.searching) launcher.activateResult(launcher.results[launcher.resultIndex]);
              else if (launcher.showHidden) launcher.visibilityAction(launcher.apps[launcher.selected]);
              else launcher.execute(launcher.apps[launcher.selected]);
            }
          }
          Pill {
            text:"×"; textSize:17; implicitWidth:28; width:28; visible:!!query.text
            anchors { right:parent.right; rightMargin:8; verticalCenter:parent.verticalCenter }
            onClicked:{ query.clear(); query.forceActiveFocus(); }
          }
        }
        Item {
          id:appView
          anchors { left:field.left; right:field.right; top:field.bottom; topMargin:8 }
          height:28
          Row {
            visible:launcher.searching && !launcher.calculation
            anchors.left:parent.left; anchors.verticalCenter:parent.verticalCenter; spacing:3
            Repeater {
              model:launcher.scopes
              Pill {
                required property var modelData
                text:modelData.label; chosen:launcher.scope===modelData.key; focusPolicy:Qt.NoFocus
                onClicked:{ launcher.scope=modelData.key; query.forceActiveFocus(); }
              }
            }
          }
          Label {
            visible:!launcher.openFolder && (!launcher.searching || !!launcher.calculation)
            x:6; anchors.verticalCenter:parent.verticalCenter
            text:launcher.calculation ? "Калькулятор" : launcher.showHidden ? "Скрытые приложения" : "Приложения"
            color:glass.muted; font.weight:Font.DemiBold
          }
          Pill {
            visible:!launcher.openFolder && !launcher.searching
            anchors.right:parent.right; anchors.verticalCenter:parent.verticalCenter
            text:launcher.showHidden ? "‹  Назад" : glass.hiddenAppIds.length ? "Скрытые · "+glass.hiddenAppIds.length : "Скрытые"
            chosen:launcher.showHidden; focusPolicy:Qt.NoFocus
            onClicked:launcher.toggleHidden()
          }
        }
        Item {
          visible:launcher.searching
          anchors { left:field.left; right:field.right; top:appView.bottom; topMargin:8; bottom:resultFooter.top; bottomMargin:7 }
          Rectangle {
            visible:!!launcher.calculation
            anchors { left:parent.left; right:parent.right; top:parent.top }
            id:calcCard
            height:Math.min(76,parent.height); radius:11; color:glass.accentTint(.13); border.width:1; border.color:glass.accentTint(.28)
            Label {
              anchors { left:parent.left; leftMargin:16; right:copyBtn.left; rightMargin:12; verticalCenter:parent.verticalCenter }
              text:launcher.calculation?.error || (launcher.calculation?.result ? "= "+launcher.calculation.result : "")
              textFormat:Text.PlainText; elide:Text.ElideRight; font.pixelSize:launcher.calculation?.error ? 17 : 30
              font.weight:Font.DemiBold
            }
            Pill {
              id:copyBtn; text:launcher.copied ? "Скопировано" : "Копировать"
              visible:!!launcher.calculation?.result; chosen:true; focusPolicy:Qt.NoFocus
              anchors { verticalCenter:parent.verticalCenter; right:parent.right; rightMargin:13 }
              onClicked:launcher.copyCalculation()
            }
          }
          ListView {
            id:resultView
            visible:launcher.searching && !launcher.calculation
            anchors.fill:parent; clip:true; model:visible ? launcher.results : []
            spacing:2; boundsBehavior:Flickable.StopAtBounds
            QQC.ScrollBar.vertical:GlassScrollBar { policy:QQC.ScrollBar.AsNeeded }
            delegate:QQC.AbstractButton {
              id:resultButton
              required property int index
              required property var modelData
              width:resultView.width-7; height:44
              hoverEnabled:true; focusPolicy:Qt.NoFocus
              Accessible.name:modelData.name
              background:Rectangle { radius:9; color:resultButton.index===launcher.resultIndex ? glass.accentTint(.25) : resultButton.hovered ? glass.accentTint(.16) : "transparent" }
              Item {
                x:10; width:27; height:27; anchors.verticalCenter:parent.verticalCenter
                IconImage {
                  visible:resultButton.modelData.kind==="app"
                  anchors.fill:parent; source:visible ? glass.pinIcon(resultButton.modelData.item) : ""
                }
                Glyph {
                  visible:resultButton.modelData.kind!=="app"; anchors.centerIn:parent
                  mark:resultButton.modelData.kind==="window" ? "work" : "files"
                }
              }
              Label {
                id:resultType
                visible:launcher.scope==="all"
                anchors { right:parent.right; rightMargin:12; verticalCenter:parent.verticalCenter }
                width:visible ? implicitWidth : 0; color:glass.accent; font.pixelSize:11
                text:resultButton.modelData.kind==="file" ? (resultButton.modelData.entryType==="directory" ? "Папка" : "Файл") :
                  resultButton.modelData.kind==="window" ? "Окно" : resultButton.modelData.kind==="folder" ? "Папка" : ""
              }
              Label {
                anchors { left:parent.left; leftMargin:46; right:resultType.left; rightMargin:13; top:parent.top; topMargin:5 }
                text:resultButton.modelData.name; textFormat:Text.PlainText; elide:Text.ElideRight
                font.pixelSize:14; font.weight:Font.DemiBold
              }
              Label {
                anchors { left:parent.left; leftMargin:46; right:resultType.left; rightMargin:13; bottom:parent.bottom; bottomMargin:4 }
                text:resultButton.modelData.detail || ""; textFormat:Text.PlainText; elide:Text.ElideLeft
                font.pixelSize:11; color:glass.muted
              }
              onClicked:launcher.activateResult(modelData)
              TapHandler {
                enabled:resultButton.modelData.kind==="app"; acceptedButtons:Qt.RightButton
                onTapped: p=>{
                  launcher.resultIndex=resultButton.index;
                  launcher.openContext(resultButton.modelData.item,resultButton.mapToItem(launcher.contentItem,p.position.x,p.position.y));
                }
              }
            }
          }
          Label {
            anchors.centerIn:parent
            visible: !launcher.calculation && launcher.results.length===0
            text:launcher.filePending ? "Ищу файлы…" : launcher.fileFailed ? "Не удалось выполнить поиск файлов" :
                launcher.scope==="file" && launcher.searchTerm.length<2 ? "Введите хотя бы два символа" : "Ничего не найдено"
            color:glass.muted
          }
        }
        Label {
          id:resultFooter
          visible:launcher.searching
          anchors { left:field.left; right:field.right; bottom:parent.bottom; bottomMargin:12 }
          leftPadding:5; height:24; elide:Text.ElideRight
          text:launcher.calculation ? (launcher.calculation.result ? "Enter  Скопировать" : "Пример: 1 + 1 =") :
            launcher.filePending ? "Ищу файлы в домашней папке…" :
            launcher.partialFiles ? "Показаны совпадения, найденные быстрым поиском  ·  ↑ ↓  Enter" :
            "↑ ↓  Выбрать     Enter  Открыть     Esc  Закрыть"
          color:glass.muted; font.pixelSize:11
        }
        Rectangle {
          id:folderSurface
          visible:!!launcher.openFolder
          x:grid.x-13; width:grid.width+26
          y:appView.y-4; height:Math.max(20,footer.y-y-4)
          radius:16; color:"#3412151d"; border.width:1; border.color:glass.accentTint(launcher.dragging ? .66 : .22)
          QQC.TextField {
            selectionColor:glass.accentSolid; selectedTextColor:glass.ink
            id:folderName
            anchors { horizontalCenter:parent.horizontalCenter; top:parent.top; topMargin:5 }
            width:Math.min(230,parent.width-110); height:34
            text:launcher.openFolder?.name || ""
            color:glass.ink; selectByMouse:true; horizontalAlignment:Text.AlignHCenter; maximumLength:40
            font.pixelSize:17; font.weight:Font.DemiBold
            background:Rectangle { radius:12; color:glass.accentTint(folderName.activeFocus ? .29 : .16) }
            onEditingFinished: if (launcher.openFolder && text.trim()!==launcher.openFolder.name) launcher.changeFolderName(text)
            Keys.onEscapePressed: query.forceActiveFocus()
            onAccepted: query.forceActiveFocus()
          }
          Pill { x:9; y:7; text:"‹  Назад"; onClicked:launcher.leaveFolder() }
        }
        Item {
          visible:!!launcher.dragging && !!launcher.openFolder
          z:12
          anchors { horizontalCenter:parent.horizontalCenter; bottom:parent.bottom; bottomMargin:7 }
          width:210; height:31
          Rectangle { anchors.fill:parent; radius:15; color:"#ed29292f"; border.color:glass.accentTint(.52) }
          Label { anchors.centerIn:parent; text:"Вынести из папки"; font.pixelSize:12 }
        }
        Item {
          id:grid
          visible:!launcher.searching; clip:true
          anchors { horizontalCenter:parent.horizontalCenter; top:appView.bottom; topMargin:launcher.openFolder ? 12 : 5; bottom:footer.top; bottomMargin:7 }
          width:Math.min(parent.width-38,launcher.openFolder ? Layout.choose(launcher.screen,550,564,720) : Layout.choose(launcher.screen,590,612,790))
          Grid {
            id: cells
            Item {
              id:folderReveal
              width:0; height:0
              property string token:launcher.visible ? (launcher.folderKey || "grid") : ""
              property real level:1
              readonly property bool running:folderRevealAnimation.running
              readonly property int duration:glass.motionDuration(158)
              NumberAnimation { id:folderRevealAnimation; target:folderReveal; property:"level"; from:.62; to:1; duration:folderReveal.duration; easing.type:Easing.OutCubic }
              onTokenChanged: { folderRevealAnimation.stop(); if (token) folderRevealAnimation.start(); else level=1; }
            }
            opacity:folderReveal.level
            transform:Translate { y:6*(1-folderReveal.level) }
            anchors.horizontalCenter:parent.horizontalCenter
            y: 0
            columns: launcher.columns
            Repeater {
              model: launcher.apps.slice(launcher.page*launcher.pageSize,(launcher.page+1)*launcher.pageSize)
              Item {
                id: tile
                required property int index
                required property var modelData
                readonly property var folderTile: modelData
                readonly property int absoluteIndex: launcher.page*launcher.pageSize+index
                readonly property bool selected: launcher.gridKeyboardActive && launcher.selected===absoluteIndex
                width:Math.floor(grid.width/launcher.columns); height:launcher.cellHeight
                QQC.AbstractButton {
                  id: appButton
                  anchors.fill:parent; anchors.margins:4
                  hoverEnabled:true; focusPolicy:Qt.NoFocus
                  Accessible.name:tile.modelData.name
                  background:Rectangle {
                    radius:12; color:tile.selected ? glass.accentTint(.22) : appButton.hovered ? glass.accentTint(.14) : "transparent"
                    border.width:tile.selected ? 1 : 0; border.color:glass.accentTint(.38)
                  }
                  IconImage {
                    id:appIcon
                    anchors { horizontalCenter:parent.horizontalCenter; top:parent.top; topMargin:8 }
                    implicitSize:46
                    visible:!tile.modelData.folder
                    opacity:launcher.dragging?.id===tile.modelData.id ? 0.35 : 1
                    source:visible ? glass.pinIcon(tile.modelData) : ""
                  }
                  Rectangle {
                    id:folderBadge
                    anchors.fill:appIcon; visible:!!tile.modelData.folder
                    radius:12; color:"#4645454b"; border.width:1; border.color:glass.accentTint(.41); clip:true
                    Item {
                      width:32; height:32; anchors.centerIn:parent
                      clip:true
                      Grid {
                        id:folderMiniGrid
                        columns:2; spacing:4
                        Repeater {
                          model:tile.modelData.items?.slice(0,4) || []
                          IconImage {
                            required property var modelData
                            implicitSize:14; width:14; height:14
                            source:glass.pinIcon(modelData)
                          }
                        }
                      }
                    }
                  }
                  Label {
                    anchors { left:parent.left; right:parent.right; margins:5; top:appIcon.bottom; topMargin:6 }
                    height:26; text:tile.modelData.name; textFormat:Text.PlainText
                    horizontalAlignment:Text.AlignHCenter; wrapMode:Text.WrapAtWordBoundaryOrAnywhere; maximumLineCount:2; elide:Text.ElideRight; font.pixelSize:13
                  }
                  onClicked: if (!launcher.dragging) { if (launcher.showHidden) launcher.visibilityAction(tile.modelData); else launcher.execute(tile.modelData); }
                  DragHandler {
                    id:appDrag
                    target:null; acceptedButtons:Qt.LeftButton
                    enabled:!tile.modelData.folder && !launcher.showHidden && (!query.text.trim() || !!launcher.openFolder)
                    onCentroidChanged: if (active) launcher.dragPosition=appButton.mapToItem(launcher.contentItem,centroid.position.x,centroid.position.y)
                    onActiveChanged: {
                      if (active) {
                        launcher.closeContext();
                        launcher.dragPosition=appButton.mapToItem(launcher.contentItem,centroid.position.x,centroid.position.y);
                        launcher.dragging=tile.modelData;
                      } else if (launcher.dragging?.id===tile.modelData.id) {
                        const moved=launcher.dragging, where=launcher.dragPosition;
                        launcher.dragging=null;
                        Qt.callLater(()=>{ if (launcher.visible) launcher.dragTo(moved,where); });
                      }
                    }
                  }
                  TapHandler {
                    acceptedButtons:Qt.RightButton
                    onTapped: point => {
                      launcher.selected=tile.absoluteIndex;
                      launcher.openContext(tile.modelData,appButton.mapToItem(launcher.contentItem,point.position.x,point.position.y));
                    }
                  }
                }
              }
            }
          }
          Label { anchors.centerIn:parent; text:launcher.showHidden && !query.text ? "Нет скрытых приложений" : "Ничего не найдено"; color:glass.muted; visible:!launcher.apps.length }
        }
        IconImage {
          visible:!!launcher.dragging
          x:launcher.dragPosition.x-25; y:launcher.dragPosition.y-25
          implicitSize:50; z:20; opacity:.87
          source:visible ? glass.pinIcon(launcher.dragging) : ""
        }
        Label {
          visible:!launcher.searching && !launcher.openFolder && launcher.pageCount===1 && !launcher.showHidden && !launcher.dragging && !launcher.contextApp
          anchors { left:field.left; right:field.right; bottom:parent.bottom; bottomMargin:10 }
          leftPadding:5; height:20; text:"Файлы, окна и калькулятор  ·  1 + 1 ="; color:glass.muted; font.pixelSize:11
          elide:Text.ElideRight
        }
        Row {
          id:footer
          anchors { bottom:parent.bottom; bottomMargin:14; horizontalCenter:parent.horizontalCenter }
          spacing:12
          visible: !launcher.searching && launcher.pageCount > 1
          Pill { text:"‹"; enabled:launcher.page>0; onClicked:launcher.showPage(launcher.page-1) }
          Label {
            height:25; text:(launcher.page+1)+" / "+launcher.pageCount
            horizontalAlignment:Text.AlignHCenter; color:glass.muted; font.pixelSize:12
          }
          Pill { text:"›"; enabled:launcher.page+1<launcher.pageCount; onClicked:launcher.showPage(launcher.page+1) }
        }
        Item {
          anchors.fill:parent
          visible:!!launcher.contextApp
          z:50
          MouseArea { anchors.fill:parent; acceptedButtons:Qt.LeftButton | Qt.RightButton; onClicked:launcher.closeContext() }
          Rectangle {
            id: appContextBox
            x:Math.max(14,Math.min(parent.width-width-14,launcher.contextPosition.x))
            y:Math.max(14,Math.min(parent.height-height-14,launcher.contextPosition.y))
            width:220; height:Math.min(launcher.height-24,appContextColumn.implicitHeight+12); radius:13
            color:"#fa25252b"; border.width:1; border.color:glass.accentTint(.34)
            Flickable {
              anchors.fill:parent; anchors.margins:6; clip:true; boundsBehavior:Flickable.StopAtBounds
              contentWidth:width; contentHeight:appContextColumn.implicitHeight
              QQC.ScrollBar.vertical:GlassScrollBar { policy:QQC.ScrollBar.AsNeeded }
            Column {
              id:appContextColumn
              width:parent.width;
              spacing:2
              Label {
                width:parent.width-12; x:6; height:26
                text:launcher.contextFolderMode ? "Выбрать папку" : (launcher.contextApp?.name || "")
                textFormat:Text.PlainText; elide:Text.ElideRight; font.weight:Font.DemiBold
              }
              Rectangle { width:parent.width; height:1; color:"#2aebf0fa" }
              Repeater {
                model:launcher.contextFolderMode ? [
                  {text:"‹  Назад",type:"folders"},
                  ...glass.appFolders.filter(f=>!f.members.includes(launcher.contextApp?.id)).map(f=>({text:f.name,type:"fileIntoFolder",key:f.key}))
                ] : launcher.showHidden ? [
                  {text:"Вернуть в поиск",type:"visibility"}
                ] : [
                  ...(glass.isPinned(launcher.contextApp?.id) ? [] : [{text:"Закрепить в доке",type:"pin"}]),
                  ...(launcher.openFolder ? [{text:"Убрать из папки",type:"takeOut"}] : []),
                  ...(glass.appFolders.some(f=>!f.members.includes(launcher.contextApp?.id)) ? [{text:"Переместить в папку…",type:"folders"}] : []),
                  {text:"Скрыть приложение",type:"visibility"}
                ]
                QQC.AbstractButton {
                  id:appContextAction
                  required property var modelData
                  hoverEnabled:true; focusPolicy:Qt.NoFocus
                  width:parent.width; height:31
                  background:Rectangle { radius:7; color:appContextAction.hovered ? glass.accentTint(.23) : "transparent" }
                  contentItem:Label { text:appContextAction.modelData.text; textFormat:Text.PlainText; leftPadding:8; elide:Text.ElideRight }
                  onClicked: {
                    const app=launcher.contextApp;
                    if (modelData.type==="visibility") launcher.visibilityAction(app);
                    else if (modelData.type==="takeOut") launcher.takeOut(app);
                    else if (modelData.type==="folders") launcher.contextFolderMode=!launcher.contextFolderMode;
                    else if (modelData.type==="fileIntoFolder") launcher.moveToFolder(app,modelData.key);
                    else {
                      launcher.closeContext();
                      launcher.pin(app);
                      query.forceActiveFocus();
                    }
                  }
                }
              }
            }
            }
          }
        }
      }
    }

}
