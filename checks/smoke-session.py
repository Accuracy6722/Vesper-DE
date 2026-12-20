#!/usr/bin/env python3
"""Exercise the release payload in a temporary nested Hyprland session.

Run as a regular user inside an existing Wayland desktop with a separate D-Bus:
dbus-run-session -- python3 checks/smoke-session.py . /path/to/test-log-dir
"""
from pathlib import Path
import json, os, shutil, subprocess as sp, sys, tempfile, time

release = Path(sys.argv[1]).resolve()
logdir = Path(sys.argv[2]).resolve()
logdir.mkdir(parents=True, exist_ok=True)
original_runtime = Path(os.environ["XDG_RUNTIME_DIR"])
original_wayland = Path(os.environ["WAYLAND_DISPLAY"])
if not original_wayland.is_absolute():
    original_wayland = original_runtime / original_wayland
assert original_wayland.is_socket(), "Host Wayland compositor not found"
procs = []
def cmd(*args, timeout=8):
    return sp.check_output(args, text=True, timeout=timeout, stderr=sp.STDOUT, env=env).strip()
def j(*args):
    return json.loads(cmd(*args))
def until(fn, timeout=9):
    end=time.monotonic()+timeout
    while time.monotonic()<end:
        try:
            if value:=fn(): return value
        except (ValueError,OSError,sp.SubprocessError): pass
        time.sleep(.12)
    return None
def spawn(*args, log):
    with (logdir/log).open("ab") as f:
        p=sp.Popen(args,stdin=sp.DEVNULL,stdout=f,stderr=f,env=env,start_new_session=True)
    procs.append(p)
    return p
def ipc(fn,*a,target='glass'):
    return cmd("vesper-ipc","call",target,fn,*a)
with tempfile.TemporaryDirectory(prefix="vrc.",dir="/tmp") as work:
    home=Path(work)/"home"; home.mkdir()
    runtime=Path(work)/"run"; runtime.mkdir(mode=0o700)
    cfg=home/".config"; shutil.copytree(release/"payload/config",cfg)
    # Simulate somebody already having a distinct Quickshell default profile.
    foreign=cfg/"quickshell/shell.qml"
    foreign.write_text("// Foreign desktop sentinel; never start this configuration.\n")
    binpath=home/".local/bin"; binpath.parent.mkdir()
    shutil.copytree(release/"payload/bin",binpath)
    testconfig=cfg/"vesper/hypr/hyprland.lua"; assert testconfig.is_file()
    # Restrict only this nested compositor; do not invoke the login/session installer.
    with testconfig.open("a") as f:
        f.write('\nhl.monitor({output="VESPERQA",mode="1280x720@60",position="0x0",scale=1})\nhl.config({xwayland={enabled=false}})\n')
    env=os.environ.copy()
    for k in ("DISPLAY","HYPRLAND_INSTANCE_SIGNATURE","QT_SCALE_FACTOR","QT_SCREEN_SCALE_FACTORS"):
        env.pop(k,None)
    env.update(HOME=str(home),XDG_CONFIG_HOME=str(cfg),XDG_STATE_HOME=str(home/".local/state"),XDG_DATA_HOME=str(home/".local/share"),XDG_CACHE_HOME=str(home/".cache"),XDG_RUNTIME_DIR=str(runtime),WAYLAND_DISPLAY=str(original_wayland),AQ_NO_KMS_REQUIREMENT="1",
               DBUS_SYSTEM_BUS_ADDRESS=f"unix:path={runtime}/no-host-system-bus",PIPEWIRE_REMOTE="vesper-qa-isolated",PATH=str(binpath)+":"+env.get("PATH","/usr/bin"))
    try:
        spawn("Hyprland","-c",str(testconfig),log="hyprland.log")
        socket=until(lambda:next(iter(runtime.glob("hypr/*/.socket.sock")),None),12)
        assert socket, "Nested Hyprland did not start"
        env["HYPRLAND_INSTANCE_SIGNATURE"]=socket.parent.name
        env["WAYLAND_DISPLAY"]=str(until(lambda:next((s for s in runtime.glob("wayland-*") if s.is_socket()),None)))
        assert env["WAYLAND_DISPLAY"]!="None"
        cmd("hyprctl","output","create","headless","VESPERQA")
        cmd("hyprctl","dispatch",'hl.dsp.focus({monitor="VESPERQA"})')
        assert not cmd("hyprctl","configerrors")
        if not until(lambda:"closed" in ipc("status"),3):
            spawn("vesper-start",log="quickshell.log")
        assert until(lambda:"closed" in ipc("status"),12)
        prefs=until(lambda:(lambda z:z if not z["busy"] else None)(json.loads(ipc("settingsStatus"))))
        assert prefs and not prefs.get("error"),prefs
        print("Loaded fresh Vesper preferences and shell.",flush=True)
        for action,expect in [("control","controls"),("wifi","wifi"),("bluetooth","bluetooth"),("launcher","apps"),("calendar","calendar"),("shortcuts","shortcuts"),("screenshot","capture")]:
            ipc("close")
            ipc(action)
            assert until(lambda:f"; {expect};" in ipc("status"),4),action
        ipc("close"); ipc("settings","0")
        assert until(lambda:any(w.get("title")=="Настройки Vesper" and w.get("floating") for w in j("hyprctl","-j","clients")))
        ipc("close")
        apps=[]
        for title,desk,color in [("A",81,"#354755"),("B",82,"#654b4f")]:
            cmd("hyprctl","dispatch",f'hl.dsp.focus({{workspace={desk}}})')
            win=spawn("kitty","--class",f"vesper-smoke-{title}","--title",f"Vesper QA {title}","-o",f"background={color}","/usr/bin/bash","-c",f"printf Vesper-{title}; sleep 80",log="kitty.log")
            assert until(lambda:any(w.get("pid")==win.pid for w in j("hyprctl","-j","clients")))
            apps.append(win)
        ipc("step","1",target="windowSwitcher")
        assert until(lambda:(lambda s:s["opened"] and s["previews"]>=1)(json.loads(ipc("status",target="windowSwitcher"))))
        ipc("accept",target="windowSwitcher")
        assert until(lambda:j("hyprctl","-j","activewindow").get("pid")==apps[0].pid)
        assert foreign.read_text().startswith("// Foreign desktop sentinel")
        print("Menus, settings, real preview and cross-workspace activation passed; foreign profile unchanged.",flush=True)
        if shutil.which("wl-copy",path=env["PATH"]) and shutil.which("wl-paste",path=env["PATH"]):
            p=sp.Popen(["wl-copy","--foreground","--type","text/plain;charset=utf-8"],env=env,stdin=sp.PIPE,stdout=sp.DEVNULL,stderr=sp.DEVNULL,start_new_session=True)
            procs.append(p);p.stdin.write("Vesper clipboard".encode());p.stdin.close()
            assert until(lambda:cmd("wl-paste","--no-newline")=="Vesper clipboard")
            print("System wl-copy/wl-paste verified inside test display.",flush=True)
        else:
            print("System wl-clipboard commands unavailable in this test PATH.",flush=True)
    finally:
        try: cmd("hyprctl","dispatch","hl.dsp.exit()",timeout=2)
        except (OSError,sp.SubprocessError):pass
        for p in reversed(procs):
            if p.poll() is None:p.terminate()
        for p in reversed(procs):
            try:p.wait(timeout=2)
            except sp.TimeoutExpired:p.kill()
