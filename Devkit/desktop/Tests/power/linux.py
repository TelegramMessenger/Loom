import os
import subprocess
import sys

import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

SERVICE = "org.freedesktop.UPower"
DEVICE = SERVICE + ".Device"
PROPERTIES = "org.freedesktop.DBus.Properties"
PATH = "/org/freedesktop/UPower/devices/DisplayDevice"


class Display(dbus.service.Object):
    def __init__(self, level):
        self.bus = dbus.SessionBus(private=True)
        super().__init__(self.bus, PATH)
        self.level = level
        self.hold = None
        self.bus.request_name(SERVICE)

    @dbus.service.method(PROPERTIES, in_signature="s", out_signature="a{sv}", async_callbacks=("reply", "error"))
    def GetAll(self, interface, reply, error):
        assert interface == DEVICE
        properties = {"IsPresent": dbus.Boolean(self.level is not None), "Percentage": dbus.Double(self.level or 0)}
        if self.hold:
            self.late = lambda: reply(properties)
            self.hold()
            self.hold = None
        else:
            reply(properties)

    @dbus.service.signal(PROPERTIES, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass


class Controller(dbus.service.Object):
    def __init__(self):
        self.bus = dbus.SessionBus(private=True)
        super().__init__(self.bus, "/test")
        self.bus.request_name("test.Power")
        self.display = Display(41.25)

    @dbus.service.method("test.Power", in_signature="s", out_signature="", async_callbacks=("reply", "error"))
    def Step(self, name, reply, error):
        if name == "change":
            self.display.level = 15
            self.display.PropertiesChanged(DEVICE, {}, ["Percentage"])
        elif name == "remove":
            self.display.level = None
            self.display.PropertiesChanged(DEVICE, {"IsPresent": dbus.Boolean(False)}, [])
        elif name == "hold":
            self.display.level = 7
            self.display.hold = reply
            self.display.PropertiesChanged(DEVICE, {}, ["Percentage"])
            return
        elif name == "stop":
            self.old = self.display
            self.old.bus.release_name(SERVICE)
        elif name == "restart":
            self.display = Display(60)
        elif name == "late":
            self.old.late()
        elif name == "silent":
            self.display.level = 30
        else:
            raise ValueError(name)
        reply()


def finished(pid, status):
    child.returncode = os.waitstatus_to_exitcode(status)
    loop.quit()


if sys.argv[1:2] != ["--serve"]:
    os.execvp("dbus-run-session", ["dbus-run-session", "--", sys.executable, sys.argv[0], "--serve", *sys.argv[1:]])

DBusGMainLoop(set_as_default=True)
controller = Controller()
loop = GLib.MainLoop()
env = os.environ | {"DBUS_SYSTEM_BUS_ADDRESS": os.environ["DBUS_SESSION_BUS_ADDRESS"], "LOOM_POWER_SMOKE": "1"}
child = subprocess.Popen(["dbus-run-session", "--", *sys.argv[2:]], env=env)
GLib.child_watch_add(child.pid, finished)
loop.run()
sys.exit(child.returncode)
