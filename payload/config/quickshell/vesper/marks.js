.pragma library
.import Quickshell as QS

const aliases = {
  "apps": "view-app-grid-symbolic",
  "search": "system-search-symbolic",
  "bell": "preferences-system-notifications-symbolic",
  "control": "emblem-system-symbolic",
  "wifi": "network-wireless-signal-excellent-symbolic",
  "battery": "battery-level-80-symbolic",
  "moon": "weather-clear-night-symbolic",
  "sun": "display-brightness-symbolic",
  "volume": "audio-volume-high-symbolic",
  "shield": "security-high-symbolic",
  "music": "multimedia-player-symbolic",
  "power": "system-shutdown-symbolic",
  "reboot": "system-reboot-symbolic",
  "work": "view-grid-symbolic",
  "chat": "mail-message-new-symbolic",
  "terminal": "utilities-terminal-symbolic",
  "files": "folder-symbolic",
  "download": "folder-download-symbolic",
  "trash": "user-trash-symbolic",
  "vpn": "network-vpn-symbolic",
  "plane": "airplane-mode-symbolic",
  "bluetooth": "bluetooth-active-symbolic",
  "headphones": "audio-headphones-symbolic",
  "next": "media-skip-forward-symbolic",
  "previous": "media-skip-backward-symbolic",
  "play": "media-playback-start-symbolic",
  "pause": "media-playback-pause-symbolic",
  "system": "preferences-system-symbolic",
};
function icon(mark) {
  if (mark === "vesper-mark") return Qt.resolvedUrl("icons/vesper-mark.svg");
  const path = QS.Quickshell.iconPath(aliases[mark] || "application-x-executable-symbolic", true);
  return path || Qt.resolvedUrl("icons/application-fallback.svg");
}
