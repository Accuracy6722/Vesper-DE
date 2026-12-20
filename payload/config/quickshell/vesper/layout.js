.pragma library

// ShellScreen gives logical pixels. Qt/Wayland apply the output's scale separately.
function width(screen) { return Math.max(1, Number(screen?.width) || 1920); }
function height(screen) { return Math.max(1, Number(screen?.height) || 1080); }
function compact(screen) { return width(screen) < 1440 || height(screen) < 830; }
function wide(screen) { return width(screen) >= 2400 && height(screen) >= 1200; }
function choose(screen, small, normal, large) { return compact(screen) ? small : wide(screen) ? large : normal; }
function fit(desired, extent, before, after) { return Math.max(1, Math.min(Math.round(desired), Math.floor(extent - before - after))); }
function inset(screen) { return choose(screen, 10, 15, 20); }
function panelWidth(screen, base) { return fit(base + choose(screen, -12, 0, 62), width(screen), inset(screen), inset(screen)); }
function popupTop(screen, barHeight, proportion, maximum) {
    return Math.max(barHeight + 5, Math.min(maximum, Math.round(height(screen) * proportion)));
}
function dockSlots(screen) { return Math.max(6, Math.floor((width(screen) - 74) / 28)); }
