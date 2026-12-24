"""Check the words Orca would speak, without starting a speech service."""
import tempfile

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
gi.require_version("Atspi", "2.0")

from gi.repository import Atspi
from orca import script_manager, settings_manager


def visit(node):
    yield node
    for i in range(node.get_child_count()):
        child = node.get_child_at_index(i)
        if child:
            yield from visit(child)


Atspi.init()
with tempfile.TemporaryDirectory() as folder:
    settings_manager.getManager().activate(folder, {"enableSpeech": False, "enableBraille": False})
    nodes = {obj.get_name(): obj for obj in visit(Atspi.get_desktop(0))}
    for label in ("Save", "Name", "Secret", "Volume"):
        obj = nodes[label]
        script = script_manager.getManager().getScript(obj.get_application(), obj)
        speech = script.speechGenerator.generateSpeech(obj)
        words = [part for part in speech if isinstance(part, str)]
        assert label in words, words
        if label == "Name":
            assert "A😀B" in words, words
        if label == "Secret":
            assert "A😀B" not in words, words
        print("LINUX_ORCA_PASS", *words)
