"""Fixture services on the disposable session bus, also used as the test system bus."""
from gi.repository import Gio, GLib
import os

bus = Gio.bus_get_sync(Gio.BusType.SESSION)
login = "org.freedesktop.login1"
power = "org.freedesktop.UPower"
saver = "org.freedesktop.ScreenSaver"
manager = "/org/freedesktop/login1"
screen = "/org/freedesktop/ScreenSaver"
session = manager + "/session/test"
r, w = os.pipe()
loop = GLib.MainLoop()


def call(conn, sender, path, iface, method, params, reply):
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
    bus.register_object(path, info, call, lambda *args: GLib.Variant(*values[args[-1]]), None)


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
