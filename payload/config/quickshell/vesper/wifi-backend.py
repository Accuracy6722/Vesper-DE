#!/usr/bin/env python3
"""Vesper / NetworkManager bridge. Replies are JSON lines; secrets only on stdin."""
import json
import re
import sys
import threading
import time
import uuid
import gi

gi.require_version("NM", "1.0")
from gi.repository import Gio, GLib, NM

STOP = GLib.SOURCE_REMOVE
SEC = getattr(NM, "80211ApSecurityFlags")
AP = getattr(NM, "80211ApFlags")
WIFI = "802-11-wireless"
PASSWORD_SECURITY = {"WPA", "WPA2", "WPA2/WPA3", "WPA3", "WEP"}
NEW_SECURITY = PASSWORD_SECURITY | {"Открытая", "OWE"}
PSK_MODE = {"WPA": "wpa-psk", "WPA2": "wpa-psk", "WPA2/WPA3": "wpa-psk", "WPA3": "sae", "WEP": "none"}
NO_SECRETS = NM.ActiveConnectionStateReason.NO_SECRETS
_HEX = re.compile(r"[0-9A-Fa-f]+\Z")


def empty_dict():
    return GLib.Variant("a{sv}", {})


def security(ap):
    wpa, rsn = ap.get_wpa_flags(), ap.get_rsn_flags()
    caps = wpa | rsn
    if caps & SEC.KEY_MGMT_PSK:
        return ("WPA2/WPA3" if caps & SEC.KEY_MGMT_SAE else
                "WPA2" if rsn & SEC.KEY_MGMT_PSK else "WPA")
    if caps & SEC.KEY_MGMT_SAE:
        return "WPA3"
    if caps & (SEC.KEY_MGMT_OWE | SEC.KEY_MGMT_OWE_TM):
        return "OWE"
    if caps & (SEC.KEY_MGMT_802_1X | SEC.KEY_MGMT_EAP_SUITE_B_192):
        return "802.1X"
    if ap.get_flags() & AP.PRIVACY:
        return "WEP" if not caps else "Неизвестная защита"
    return "Открытая"


def profile_security(profile):
    ws = profile.get_setting_wireless_security()
    if ws is None:
        return "Открытая"
    return {"none": "WEP", "wpa-psk": "WPA2", "wpa-none": "WPA",
            "sae": "WPA3", "owe": "OWE", "wpa-eap": "802.1X",
            "wpa-eap-suite-b-192": "802.1X", "ieee8021x": "802.1X"}.get(
                ws.get_key_mgmt(), "Неизвестная защита")


def ssid_bytes(ssid):
    return ssid.get_data() if ssid else b""


def display_name(raw, fallback=""):
    if not raw:
        return fallback
    converted = NM.utils_ssid_to_utf8(raw)
    return "".join(c if c.isprintable() else "�" for c in (converted or fallback))


def valid_password(kind, password):
    if not isinstance(password, str) or "\x00" in password:
        return False
    length = len(password.encode("utf-8"))
    if kind == "WEP":
        return length in {5, 13} or (length in {10, 26} and bool(_HEX.fullmatch(password)))
    if kind == "WPA3":
        return 1 <= length <= 63
    return 8 <= length <= 63 or (length == 64 and bool(_HEX.fullmatch(password)))


def profile_for(device, ap, profiles, active_uuid):
    candidates = [p for p in profiles if device.connection_compatible(p) and ap.connection_valid(p)]
    return max(candidates, key=lambda p: (
        bool(active_uuid and p.get_uuid() == active_uuid),
        p.get_setting_connection().get_timestamp(),
        bool(p.get_setting_connection().get_autoconnect()),
    ), default=None)


def set_password(connection, kind, password):
    ss = connection.get_setting_wireless_security()
    if ss is None:
        ss = NM.SettingWirelessSecurity.new()
        connection.add_setting(ss)
        ss.set_property("key-mgmt", PSK_MODE[kind])
    if ss.get_key_mgmt() == "none":
        ss.set_property("wep-key0", password)
        ss.set_property("wep-key-type", NM.WepKeyType.KEY)
        ss.set_property("wep-key-flags", 0)
    else:
        ss.set_property("psk", password)
        ss.set_property("psk-flags", 0)


def make_profile(raw, kind, password, auto):
    simple = NM.SimpleConnection.new()
    base = NM.SettingConnection.new()
    base.set_property("type", WIFI)
    base.set_property("id", display_name(raw, "Wi-Fi"))
    base.set_property("uuid", str(uuid.uuid4()))
    base.set_property("autoconnect", auto)
    simple.add_setting(base)
    wlan = NM.SettingWireless.new()
    wlan.set_property("ssid", GLib.Bytes.new(raw))
    wlan.set_property("mode", "infrastructure")
    simple.add_setting(wlan)
    if kind == "OWE":
        ss = NM.SettingWirelessSecurity.new()
        ss.set_property("key-mgmt", "owe")
        simple.add_setting(ss)
    elif kind in PASSWORD_SECURITY:
        set_password(simple, kind, password)
    return simple


class Backend:
    def __init__(self, client, emit):
        self.client, self.emit = client, emit
        self.entries = {}
        self.mutating = False
        self.scanning = False
        self.transient_replacements = {}

    def reply(self, rid, ok=True, **info):
        self.emit(dict(id=rid, ok=ok, **info))

    def fail(self, rid, error, **details):
        self.reply(rid, False, error=error, **details)

    def wifi_devices(self):
        return [d for d in self.client.get_devices()
                if isinstance(d, NM.DeviceWifi) and d.get_managed()]

    def list(self, rid):
        enabled = self.client.wireless_get_enabled()
        devices = self.wifi_devices()
        all_profiles = self.client.get_connections()
        if not self.mutating:
            known = {p.get_uuid() for p in all_profiles}
            self.transient_replacements = {
                k: v for k, v in self.transient_replacements.items() if k in known}
        profiles = [c for c in all_profiles if c.get_connection_type() == WIFI
                    and c.get_setting_wireless() and c.get_uuid() not in self.transient_replacements]
        entries = {}
        represented = set()
        for d in devices:
            active, active_ap = d.get_active_connection(), d.get_active_access_point()
            active_uuid = active.get_uuid() if active else None
            active_uuid = self.transient_replacements.get(active_uuid, active_uuid)
            for ap in d.get_access_points():
                raw = ssid_bytes(ap.get_ssid())
                if not raw:
                    continue
                kind = security(ap)
                key = "ap:" + raw.hex() + ":" + kind
                online = bool(active_ap and active_ap.get_path() == ap.get_path()
                              and active and active.get_state() == NM.ActiveConnectionState.ACTIVATED)
                profile = profile_for(d, ap, profiles, active_uuid)
                if profile:
                    represented.add(profile.get_uuid())
                entry = dict(key=key, name=display_name(raw, "Wi-Fi"), strength=int(ap.get_strength()),
                             active=online, saved=profile is not None, inRange=True,
                             secured=kind != "Открытая", security=kind,
                             requiresPassword=kind in PASSWORD_SECURITY,
                             autoconnect=bool(profile and profile.get_setting_connection().get_autoconnect()),
                             supported=profile is not None or kind in NEW_SECURITY,
                             device=d, ap=ap, profile=profile, raw=raw)
                old = entries.get(key)
                if old is None or (entry["active"], entry["saved"], entry["strength"]) > (
                        old["active"], old["saved"], old["strength"]):
                    entries[key] = entry
        for p in profiles:
            if p.get_uuid() in represented:
                continue
            d = next((d for d in devices if d.connection_compatible(p)), None)
            raw = ssid_bytes(p.get_setting_wireless().get_ssid())
            key = "profile:" + p.get_uuid()
            kind = profile_security(p)
            active = d.get_active_connection() if d else None
            active_uuid = active.get_uuid() if active else None
            active_uuid = self.transient_replacements.get(active_uuid, active_uuid)
            online = bool(active and active_uuid == p.get_uuid()
                          and active.get_state() == NM.ActiveConnectionState.ACTIVATED)
            hidden = bool(p.get_setting_wireless().get_hidden())
            entries[key] = dict(key=key, name=display_name(raw, p.get_id()), strength=0, active=online,
                               saved=True, inRange=False, hidden=hidden,
                               secured=kind != "Открытая", security=kind,
                               requiresPassword=kind in PASSWORD_SECURITY,
                               supported=bool(d), autoconnect=bool(p.get_setting_connection().get_autoconnect()),
                               device=d, ap=None, profile=p, raw=raw)
        self.entries = entries
        display = sorted(entries.values(), key=lambda e: (
            not e["active"], not e["inRange"], -e["strength"], e["name"].casefold()))
        self.reply(rid, enabled=bool(enabled), available=bool(devices),
                   hardwareEnabled=bool(self.client.wireless_hardware_get_enabled()),
                   networks=[{k: v for k, v in e.items() if k not in {"device", "ap", "profile", "raw"}}
                             for e in display])

    def scan(self, rid):
        if self.scanning:
            return self.list(rid)
        devices = self.wifi_devices()
        if not devices or not self.client.wireless_get_enabled():
            return self.list(rid)
        self.scanning = True
        started = time.monotonic()
        initial = [d.get_last_scan() for d in devices]
        pending = len(devices)
        accepted = False
        cancel = Gio.Cancellable()

        def requested(device, result, *_):
            nonlocal pending, accepted
            pending -= 1
            try:
                accepted = device.request_scan_finish(result) or accepted
            except GLib.Error:
                pass

        def tick():
            elapsed = time.monotonic() - started
            changed = any(d.get_last_scan() != stamp for d, stamp in zip(devices, initial))
            if elapsed >= 5 or changed or (not pending and not accepted):
                self.scanning = False
                cancel.cancel()
                self.list(rid)
                return STOP
            return GLib.SOURCE_CONTINUE

        for d in devices:
            d.request_scan_async(cancel, requested, None)
        GLib.timeout_add(200, tick)

    def start_mutation(self, rid):
        if self.mutating:
            self.fail(rid, "Дождитесь завершения предыдущей операции.")
            return False
        self.mutating = True
        return True

    def done(self, rid, ok=True, **info):
        self.mutating = False
        self.reply(rid, ok, **info)

    def auto(self, rid, entry, value):
        profile = entry["profile"]
        if profile is None or not isinstance(value, bool):
            return self.fail(rid, "Сначала подключитесь к этой сети.")
        if not self.start_mutation(rid):
            return
        try:
            # nmcli handles merging existing system/agent-owned secrets on a profile edit.
            proc = Gio.Subprocess.new(["nmcli", "-w", "8", "connection", "modify",
                "uuid", profile.get_uuid(), "connection.autoconnect", "yes" if value else "no"],
                Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE)
            def complete(subprocess, result, *_):
                try:
                    subprocess.wait_check_finish(result)
                except GLib.Error:
                    return self.done(rid, False, error="Не удалось изменить автоподключение. Проверьте права доступа.")
                self.done(rid)
            proc.wait_check_async(None, complete, None)
        except GLib.Error:
            self.done(rid, False, error="Не удалось изменить автоподключение.")

    def disconnect(self, rid, entry):
        d = entry["device"]
        if not entry["active"] or not d:
            return self.reply(rid)
        if not self.start_mutation(rid):
            return
        def completed(device, result, *_):
            try:
                device.disconnect_finish(result)
            except GLib.Error:
                return self.done(rid, False, error="Не удалось отключиться от сети.")
            self.done(rid)
        d.disconnect_async(None, completed, None)

    def connect(self, rid, entry, password, auto):
        profile, device, ap = entry["profile"], entry["device"], entry["ap"]
        kind = entry["security"]
        authkind = profile_security(profile) if profile else kind
        if entry["active"]:
            return self.reply(rid)
        if not device or not self.client.wireless_get_enabled():
            return self.fail(rid, "Сначала включите Wi-Fi.")
        if ap is None and not entry.get("hidden"):
            return self.fail(rid, "Сеть вне зоны доступа.")
        if not profile and kind not in NEW_SECURITY:
            return self.fail(rid, "Сначала создайте профиль с параметрами корпоративной сети.")
        if not profile and kind in PASSWORD_SECURITY and password is None:
            return self.fail(rid, "Введите пароль Wi-Fi.", needsPassword=True)
        if password is not None:
            if authkind not in PASSWORD_SECURITY:
                return self.fail(rid, "Для этой сети нельзя задать обычный пароль.")
            if not valid_password(authkind, password):
                return self.fail(rid, "Проверьте длину и формат пароля.", needsPassword=True)
        if not self.start_mutation(rid):
            return

        cancellable = Gio.Cancellable()
        path = ap.get_path() if ap else None
        new = profile is None
        replace_secret = profile is not None and password is not None
        updated = None
        active = None
        timeout = 0
        finished = False
        state_handler = 0

        def finish(ok, **info):
            nonlocal finished
            if finished:
                return
            finished = True
            if timeout:
                GLib.source_remove(timeout)
            if active and state_handler:
                active.disconnect(state_handler)
            self.done(rid, ok, **info)

        def save_new(ac):
            saved = ac.get_connection()
            if not saved:
                return finish(False, error="Подключено, но профиль сети не удалось сохранить.")
            def completed(remote, result, *_):
                if finished:
                    return
                try:
                    remote.save_finish(result)
                except GLib.Error:
                    return finish(False, error="Подключено, но профиль сети не удалось сохранить.")
                finish(True)
            saved.save_async(cancellable, completed, None)

        def save_original():
            # Only replace the existing password once the transient profile has worked.
            def completed(remote, result, *_):
                if finished:
                    return
                try:
                    remote.update2_finish(result)
                except GLib.Error:
                    return finish(False, error="Подключено, но новый пароль не удалось сохранить.")
                finish(True)
            profile.update2(updated.to_dbus(NM.ConnectionSerializationFlags(0)),
                            NM.SettingsUpdate2Flags.TO_DISK | NM.SettingsUpdate2Flags.NO_REAPPLY,
                            empty_dict(), cancellable, completed, None)

        def on_state(ac, state, reason, *_):
            if finished:
                return
            if state == NM.ActiveConnectionState.ACTIVATED:
                if new:
                    save_new(ac)
                elif replace_secret:
                    save_original()
                else:
                    finish(True)
            elif state >= NM.ActiveConnectionState.DEACTIVATING:
                driver_reasons = {NM.DeviceStateReason.SUPPLICANT_DISCONNECT, NM.DeviceStateReason.SUPPLICANT_TIMEOUT,
                                  NM.DeviceStateReason.NO_SECRETS, NM.DeviceStateReason.SUPPLICANT_FAILED}
                needs = authkind in PASSWORD_SECURITY and (
                    reason in {NO_SECRETS, NM.ActiveConnectionStateReason.LOGIN_FAILED}
                    or device.get_state_reason() in driver_reasons)
                if needs:
                    msg = "Не удалось войти в сеть. Проверьте пароль." if password is not None else "Введите пароль Wi-Fi."
                else:
                    msg = "Не удалось подключиться. Проверьте сигнал и настройки сети."
                finish(False, error=msg, needsPassword=needs)

        def completed(client, result, *_):
            nonlocal active, state_handler
            try:
                ac = (client.add_and_activate_connection2_finish(result)[0]
                      if new or replace_secret else client.activate_connection_finish(result))
            except GLib.Error as err:
                if finished:
                    return
                # Avoid returning arbitrary remote error strings, which can include user input.
                needs = authkind in PASSWORD_SECURITY and "secrets" in err.message.lower()
                msg = "Введите пароль Wi-Fi." if needs else "NetworkManager не принял запрос на подключение."
                return finish(False, error=msg, needsPassword=needs)
            if finished:
                if ac and (new or replace_secret):
                    client.deactivate_connection_async(ac, None, None, None)
                return
            active = ac
            state_handler = ac.connect("state-changed", on_state)
            on_state(ac, ac.get_state(), ac.get_state_reason())

        def expired():
            nonlocal timeout
            timeout = 0
            cancellable.cancel()
            if active and (new or replace_secret) and active.get_state() != NM.ActiveConnectionState.ACTIVATED:
                self.client.deactivate_connection_async(active, None, None, None)
            needs = authkind in PASSWORD_SECURITY and (
                device.get_state() == NM.DeviceState.NEED_AUTH
                or device.get_state_reason() == NM.DeviceStateReason.NO_SECRETS)
            finish(False, error="Время ожидания подключения истекло.", needsPassword=needs)
            return STOP

        try:
            timeout = GLib.timeout_add_seconds(42, expired)
            if new or replace_secret:
                if new:
                    tmp = make_profile(entry["raw"], kind, password, auto if type(auto) is bool else True)
                else:
                    updated = NM.SimpleConnection.new_clone(profile)
                    set_password(updated, authkind, password)
                    tmp = NM.SimpleConnection.new_clone(updated)
                    tmp_uuid = str(uuid.uuid4())
                    tmp.get_setting_connection().set_property("uuid", tmp_uuid)
                    tmp.get_setting_connection().set_property("autoconnect", False)
                    self.transient_replacements[tmp_uuid] = profile.get_uuid()
                options = GLib.Variant("a{sv}", {"persist": GLib.Variant("s", "volatile")})
                self.client.add_and_activate_connection2(tmp, device, path, options, cancellable, completed, None)
            else:
                self.client.activate_connection_async(profile, device, path, cancellable, completed, None)
        except (GLib.Error, TypeError, ValueError):
            finish(False, error="Не удалось подготовить профиль подключения.")

    def request(self, req):
        rid = req.get("id")
        op = req.get("op")
        if not self.client.get_nm_running():
            return self.fail(rid, "NetworkManager не запущен.")
        if op == "list":
            return self.list(rid)
        if op == "rescan":
            return self.scan(rid)
        key = req.get("key")
        entry = self.entries.get(key) if isinstance(key, str) else None
        if entry is None:
            return self.fail(rid, "Сеть исчезла из списка. Обновите список и попробуйте ещё раз.")
        if op == "connect":
            return self.connect(rid, entry, req.get("password"), req.get("auto"))
        if op == "autoconnect":
            return self.auto(rid, entry, req.get("enabled"))
        if op == "disconnect":
            return self.disconnect(rid, entry)
        self.fail(rid, "Команда не поддерживается.")


def send(reply):
    print(json.dumps(reply, ensure_ascii=False, separators=(",", ":")), flush=True)


def main():
    loop = GLib.MainLoop()
    try:
        bridge = Backend(NM.Client.new(None), send)
    except GLib.Error:
        send(dict(id=None, ok=False, error="Не удалось подключиться к NetworkManager."))
        return 1

    def receive(req):
        try:
            bridge.request(req)
        except (GLib.Error, ValueError, TypeError, RuntimeError):
            bridge.fail(req.get("id"), "Не удалось выполнить операцию Wi-Fi.")
        return STOP

    def receive_loop():
        for line in sys.stdin.buffer:
            if len(line) > 16384:
                continue
            try:
                req = json.loads(line)
            except (ValueError, UnicodeDecodeError, RecursionError):
                continue
            if not isinstance(req, dict) or type(req.get("id")) not in (str, int, type(None)):
                continue
            GLib.idle_add(receive, req)
        GLib.idle_add(loop.quit)

    threading.Thread(target=receive_loop, daemon=True).start()
    try:
        loop.run()
    except (BrokenPipeError, KeyboardInterrupt):
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())

