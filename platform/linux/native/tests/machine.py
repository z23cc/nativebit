"""Fixture services on the disposable session bus, also used as the test system bus."""
from gi.repository import Gio, GLib
import os
import time

bus = Gio.bus_get_sync(Gio.BusType.SESSION)
login = "org.freedesktop.login1"
power = "org.freedesktop.UPower"
saver = "org.freedesktop.ScreenSaver"
manager = "/org/freedesktop/login1"
screen = "/org/freedesktop/ScreenSaver"
session = manager + "/session/test"
r, w = os.pipe()
loop = GLib.MainLoop()


portal = "/org/freedesktop/portal/desktop"
monitor = portal + "/session/test"
inhibitor = "org.freedesktop.portal.Inhibit"
answered = released = 0
done = False


def state(sender, n):
    bus.emit_signal(sender, portal, inhibitor, "StateChanged",
                    GLib.Variant("(oa{sv})", (monitor, {"session-state": GLib.Variant("u", n)})))


def call(conn, sender, path, iface, method, params, reply):
    global answered, released, done
    if method in ("CreateMonitor", "Inhibit") and path == portal:
        options = params.unpack()[-1]
        req = portal + "/request/" + sender[1:].replace(".", "_") + "/" + options["handle_token"]
        reply.return_value(GLib.Variant("(o)", (req,)))
        if method == "CreateMonitor":
            bus.emit_signal(sender, req, "org.freedesktop.portal.Request", "Response",
                            GLib.Variant("(ua{sv})", (0, {"session_handle": GLib.Variant("s", monitor)})))
            state(sender, 2)
        else:
            assert options["reason"] == "Unsaved" and params.unpack()[1] == 1
            register(req, "org.freedesktop.portal.Request", {"Close": ("", "")})
        return
    if method == "ReadOne":
        assert params.unpack() == ("org.freedesktop.appearance", "accent-color")
        reply.return_value(GLib.Variant("(v)", (GLib.Variant("(ddd)", (1., 0., .5)),)))
        return
    if method == "ChangeAccent":
        bus.emit_signal(sender, portal, iface, "SettingChanged",
            GLib.Variant("(ssv)", ("org.freedesktop.appearance", "accent-color", GLib.Variant("(ddd)", (0., .5, 1.)))))
        return reply.return_value(None)
    if method == "QueryEndResponse":
        assert params.unpack()[0] == monitor
        answered += 1
        reply.return_value(None)
        if answered < 3:
            state(sender, 1)
            GLib.timeout_add(40, state, sender, 2)
        return
    if method == "Close":
        if path == monitor:
            assert released == 1 and answered == 3
            done = True
            print("LINUX_LOGOUT_PASS", flush=True)
        else:
            released += 1
        return reply.return_value(None)
    if method == "AddNotification":
        ident, note = params.unpack()
        assert note["buttons"] == [{"label": "Open", "action": "nb-open"}]
        reply.return_value(None)
        GLib.timeout_add(50, lambda: bus.emit_signal(sender, portal, iface, "ActionInvoked",
                         GLib.Variant("(ssav)", (ident, "nb-open", []))) and False)
        return
    if method == "RemoveNotification":
        assert params.unpack()[0] == "a"
        return reply.return_value(None)
    if method == "PreparePrint":
        options = params.unpack()[-1]
        request = "/org/freedesktop/portal/desktop/request/" + sender[1:].replace(".", "_") + "/" + options["handle_token"]
        reply.return_value(GLib.Variant("(o)", (request,)))
        bus.emit_signal(sender, request, "org.freedesktop.portal.Request", "Response",
                        GLib.Variant("(ua{sv})", (1, {})))
        return
    if method == "ComposeEmail":
        options = params.unpack()[1]
        if "body" in options:
            assert options["body"] == "draft"
        else:
            fds = reply.get_message().get_unix_fd_list()
            assert fds.get_length() == 1 and options["attachment_fds"] == [0]
        return reply.return_value(GLib.Variant("(o)", ("/fixture",)))
    if method == "GetSessionByPID":
        return reply.return_value(GLib.Variant("(o)", (session,)))
    if method == "Inhibit" and path == manager:
        handles = Gio.UnixFDList.new()
        index = handles.append(w)
        os.close(w)
        return reply.return_value_with_unix_fd_list(GLib.Variant("(h)", (index,)), handles)
    if method == "Inhibit":
        for value in [True, False]:
            bus.emit_signal(None, screen, saver, "ActiveChanged", GLib.Variant("(b)", (value,)))
            bus.emit_signal(None, manager, login + ".Manager", "PrepareForSleep", GLib.Variant("(b)", (value,)))
        return reply.return_value(GLib.Variant("(u)", (0,)))
    assert method == "UnInhibit" and params.unpack() == (0,)
    reply.return_value(None)
    assert os.read(r, 1) == b""
    print("LINUX_INHIBIT_RELEASE_PASS", flush=True)
    assert done
    loop.quit()


def register(path, iface, methods=None, values=None):
    items = [f'<method name="{k}">' +
             ''.join(f'<arg type="{x}"/>' for x in inputs) +
             ''.join(f'<arg type="{x}" direction="out"/>' for x in outputs) + '</method>'
             for k, (inputs, outputs) in (methods or {}).items()]
    for k, (t, value) in (values or {}).items():
        items.append(f'<property name="{k}" type="{t}" access="read"/>')
    definition = f'<node><interface name="{iface}">{"".join(items)}</interface></node>'
    info = Gio.DBusNodeInfo.new_for_xml(definition).interfaces[0]
    def read(*args):
        if args[-1] in ("Active", "OnBattery"):
            time.sleep(.22)
        return GLib.Variant(*values[args[-1]])
    bus.register_object(path, info, call, read, None)


register(portal, "org.freedesktop.portal.Settings", {"ReadOne": ("ss", "v"), "ChangeAccent": ("", "")})
register(portal, inhibitor, {"CreateMonitor": (["s", "a{sv}"], "o"),
          "QueryEndResponse": ("o", ""), "Inhibit": (["s", "u", "a{sv}"], "o")})
register(monitor, "org.freedesktop.portal.Session", {"Close": ("", "")})
register(portal, "org.freedesktop.portal.Notification",
         {"AddNotification": (["s", "a{sv}"], ""), "RemoveNotification": ("s", "")},
         {"version": ("u", 2)})


register(session, login + ".Session", values={"Active": ("b", True)})
register(manager, login + ".Manager", {"GetSessionByPID": ("u", "o"), "Inhibit": ("ssss", "h")})
register("/org/freedesktop/UPower", power, values={"OnBattery": ("b", True)})
register("/org/freedesktop/UPower/devices/DisplayDevice", power + ".Device",
         values={"IsPresent": ("b", True), "Percentage": ("d", 63.0)})
register(screen, saver, {"Inhibit": ("ss", "u"), "UnInhibit": ("u", "")})
register("/org/freedesktop/portal/desktop", "org.freedesktop.portal.Print",
         {"PreparePrint": (["s", "s", "a{sv}", "a{sv}", "a{sv}"], "o")}, {"version": ("u", 3)})
register("/org/freedesktop/portal/desktop", "org.freedesktop.portal.Email",
         {"ComposeEmail": (["s", "a{sv}"], "o")})
for key in [login, power, saver, "org.freedesktop.portal.Desktop", "org.nativebit.TestReady"]:
    Gio.bus_own_name_on_connection(bus, key, Gio.BusNameOwnerFlags.NONE, None, None)
loop.run()
