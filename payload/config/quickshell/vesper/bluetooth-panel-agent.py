#!/usr/bin/env python3
"""One-shot BlueZ request bridge with an operation-scoped pairing agent."""
import json
import re
import sys
import signal
from gi.repository import Gio, GLib, GLibUnix

BLUEZ = "org.bluez"
AGENT = "/org/vesper/Desktop/Pairing"
DEVICE = "org.bluez.Device1"
MANAGER = "org.bluez.AgentManager1"
XML = """<node><interface name='org.bluez.Agent1'>
<method name='Release'/>
<method name='RequestPinCode'><arg type='o' direction='in'/><arg type='s' direction='out'/></method>
<method name='DisplayPinCode'><arg type='o'/><arg type='s'/></method>
<method name='RequestPasskey'><arg type='o' direction='in'/><arg type='u' direction='out'/></method>
<method name='DisplayPasskey'><arg type='o'/><arg type='u'/><arg type='q'/></method>
<method name='RequestConfirmation'><arg type='o'/><arg type='u'/></method>
<method name='RequestAuthorization'><arg type='o'/></method>
<method name='AuthorizeService'><arg type='o'/><arg type='s'/></method>
<method name='Cancel'/>
</interface></node>"""


def send(**fields):
    print(json.dumps(fields, ensure_ascii=False), flush=True)


class Bridge:
    def __init__(self, path):
        self.path = path
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
        self.owner = self.bus.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetNameOwner", GLib.Variant("(s)", (BLUEZ,)), None, Gio.DBusCallFlags.NONE,
            2500, None,
        ).unpack()[0]
        self.loop = GLib.MainLoop()
        self.pending = None
        self.active_pair = False
        self.done = False
        self.success = False
        self.result = ""

    def call(self, path, interface, method, args=None, timeout=3000):
        return self.bus.call_sync(self.owner, path, interface, method, args, None,
                                  Gio.DBusCallFlags.NONE, timeout, None)

    def finish(self, success, result=""):
        if self.done:
            return False
        if self.pending:
            self.pending[0].return_dbus_error("org.bluez.Error.Canceled", "Pairing ended")
            self.pending = None
        self.done = True
        self.success = success
        self.result = result
        self.loop.quit()
        return False

    def abort(self):
        if self.active_pair:
            self.bus.call(self.owner, self.path, DEVICE, "CancelPairing", None, None,
                          Gio.DBusCallFlags.NONE, 1500, None, None, None)
        return self.finish(False, "cancelled")

    def agent(self, connection, sender, path, interface, method, params, invocation):
        if sender != self.owner:
            invocation.return_dbus_error("org.bluez.Error.Rejected", "Invalid caller")
            return
        args = params.unpack()
        if method in ("Cancel", "Release"):
            invocation.return_value(None)
            self.finish(False, "cancelled")
            return
        if not self.active_pair or not args or args[0] != self.path:
            invocation.return_dbus_error("org.bluez.Error.Rejected", "Unexpected device")
            return
        if method == "DisplayPinCode" or method == "DisplayPasskey":
            code = str(args[1]) if method == "DisplayPinCode" else f"{args[1]:06d}"
            send(prompt="display", code=code)
            invocation.return_value(None)
            return
        if self.pending:
            invocation.return_dbus_error("org.bluez.Error.Rejected", "Another prompt is open")
            return
        mode = {
            "RequestPinCode": "pin",
            "RequestPasskey": "passkey",
            "RequestConfirmation": "compare",
            "RequestAuthorization": "authorize",
            "AuthorizeService": "authorize",
        }.get(method)
        if not mode:
            invocation.return_dbus_error("org.bluez.Error.Rejected", "Unsupported request")
            return
        self.pending = (invocation, mode)
        send(prompt=mode, code=f"{args[1]:06d}" if mode == "compare" else "")

    def reply(self, fd, condition):
        line = sys.stdin.readline(1024)
        if not line:
            return self.abort()
        try:
            answer = json.loads(line)
            if not isinstance(answer, dict):
                return True
        except ValueError:
            return True
        if answer.get("cancel") is True:
            return self.abort()
        if not self.pending:
            return True
        invocation, mode = self.pending
        if answer.get("ok") is not True:
            self.pending = None
            invocation.return_dbus_error("org.bluez.Error.Rejected", "User rejected")
            return True
        value = answer.get("value", "")
        result = None
        if mode in ("pin", "passkey"):
            valid = isinstance(value, str) and (
                re.fullmatch(r"[0-9]{1,6}", value) if mode == "passkey" else
                re.fullmatch(r"[\x20-\x7e]{1,16}", value)
            )
            if not valid:
                send(invalid=True)
                return True
            result = GLib.Variant("(u)", (int(value),)) if mode == "passkey" else GLib.Variant("(s)", (value,))
        self.pending = None
        invocation.return_value(result)
        send(accepted=True)
        return True

    def pair(self):
        iface = Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0]
        self.bus.register_object(AGENT, iface, self.agent, None, None)
        args = GLib.Variant("(os)", (AGENT, "KeyboardDisplay"))
        # An application agent, not the global default agent. Only our chosen
        # device may ask it for secrets; user must confirm every comparison.
        self.call("/org/bluez", MANAGER, "RegisterAgent", args)
        self.active_pair = True

        def done(bus, result, *_):
            self.active_pair = False
            try:
                bus.call_finish(result)
            except GLib.Error as exc:
                self.finish(False, Gio.DBusError.get_remote_error(exc) or "failed")
                return
            self.finish(True)

        self.bus.call(self.owner, self.path, DEVICE, "Pair", None, None,
                      Gio.DBusCallFlags.NONE, 65000, None, done, None)
        GLib.io_add_watch(sys.stdin.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, self.reply)
        GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, lambda *_: self.abort())
        GLib.timeout_add_seconds(66, self.abort)
        self.loop.run()
        return self.success, self.result


def main():
    if len(sys.argv) != 3:
        return 2
    op, path = sys.argv[1:]
    if op not in ("pair", "connect", "disconnect", "forget") or not re.fullmatch(
        r"/org/bluez/hci[0-9]+/dev_[0-9A-Fa-f]{2}(?:_[0-9A-Fa-f]{2}){5}", path
    ):
        send(ok=False, error="unsupported")
        return 1
    try:
        bridge = Bridge(path)
        if op == "pair":
            ok, error = bridge.pair()
        else:
            if op == "forget":
                bridge.call(path.rsplit("/", 1)[0], "org.bluez.Adapter1", "RemoveDevice",
                            GLib.Variant("(o)", (path,)), 6000)
            else:
                bridge.call(path, DEVICE, op.title(), timeout=24000)
            ok, error = True, ""
    except GLib.Error as exc:
        error = Gio.DBusError.get_remote_error(exc) or "failed"
        ok = (op, error) in {
            ("connect", "org.bluez.Error.AlreadyConnected"),
            ("disconnect", "org.bluez.Error.NotConnected"),
        }
    send(ok=ok, error=error)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
