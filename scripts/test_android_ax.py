"""Check Android accessibility evidence offline, without adb or an SDK."""

import unittest

import android_ax as ax


ACTIVE = "ax active=true"
SNAPSHOT = "ax revision=37 nodes=12"
INACTIVE = "ax active=false"
RESULT = "INSTRUMENTATION_RESULT: result=AX_SERVICE_OK"
CODE = "INSTRUMENTATION_CODE: -1"
OUTPUT = f"{RESULT}\n{CODE}\n"
EDITOR = "editor session=19"
VIEWPORT = (
    "viewport=Geometry[width=1080, height=2400, density=3.0, rotation=0, "
    "left=0, top=90, right=0, bottom=60, imeVisible=true, imeBottom=720]"
)
FRAME = "window=1 generation=3 status=ACCEPTED wait=0"
SERVICE_LOG = "\n".join((EDITOR, VIEWPORT, FRAME))
PACKAGE = "dev.nativebit.lifecycle"


def node(widget, text, clickable="true"):
    return (
        f'<node package="{PACKAGE}" class="android.widget.{widget}" text="{text}" '
        f'clickable="{clickable}" bounds="[10,20][300,80]"/>'
    )


HEADING = node("TextView", "今日清单", "false")
FIELDS = [node("EditText", f"private-value-{i}") for i in range(4)]
BUTTON = node("Button", "专注 0 次  ＋")


def dump(*nodes):
    return (
        f'<hierarchy rotation="0"><node package="{PACKAGE}" class="android.view.ViewGroup" '
        'bounds="[0,0][1080,2400]">' + "".join(nodes) + "</node></hierarchy>"
    )


class AndroidAxTests(unittest.TestCase):
    def test_one_publication_during_subscription(self):
        log = "\n".join((ACTIVE, FRAME, SNAPSHOT, INACTIVE))
        self.assertEqual(ax.publication(log), (37, 12))

    def test_rejects_missing_repeated_or_misordered_events(self):
        events = [ACTIVE, SNAPSHOT, INACTIVE]
        for i, event in enumerate(events):
            for copies in (0, 2):
                with self.subTest(event=event, copies=copies):
                    lines = events[:i] + [event] * copies + events[i + 1:]
                    self.assertRaises(ValueError, ax.publication, "\n".join(lines))
        for lines in ((SNAPSHOT, ACTIVE, INACTIVE), (ACTIVE, INACTIVE, SNAPSHOT)):
            with self.subTest(lines=lines):
                self.assertRaises(ValueError, ax.publication, "\n".join(lines))

    def test_rejects_invalid_revision_or_node_count(self):
        for revision, count in ((0, 12), (-1, 12), (37, 0), (37, -1), (37, "12x")):
            with self.subTest(revision=revision, count=count):
                log = f"{ACTIVE}\nax revision={revision} nodes={count}\n{INACTIVE}"
                self.assertRaises(ValueError, ax.publication, log)

    def test_service_requires_an_accepted_frame_after_keyboard_opens(self):
        log = "\n".join((FRAME, EDITOR, VIEWPORT.replace("720", "0"), FRAME, VIEWPORT, FRAME))
        self.assertEqual(ax.service_result(OUTPUT, log), 720)
        for lines in (
            (VIEWPORT, FRAME),
            ("editor session=0", VIEWPORT, FRAME),
            (VIEWPORT, EDITOR, FRAME),
            (EDITOR, VIEWPORT.replace("720", "0"), FRAME),
            (EDITOR, "imeBottom=720", FRAME),
            (EDITOR, FRAME, VIEWPORT),
            (EDITOR, VIEWPORT, "status=ACCEPTED"),
            (EDITOR, VIEWPORT, FRAME.replace("ACCEPTED", "RETRY")),
            (EDITOR, VIEWPORT, FRAME, "editor session=20"),
            (EDITOR, VIEWPORT, FRAME, VIEWPORT.replace("720", "0")),
        ):
            with self.subTest(lines=lines):
                self.assertRaises(ValueError, ax.service_result, OUTPUT, "\n".join(lines))

    def test_landscape_requires_matching_docked_ime_and_accepted_geometry(self):
        for turn in (1, 3):
            view = (VIEWPORT.replace("1080, height=2400", "2400, height=1080")
                    .replace("rotation=0", f"rotation={turn}"))
            closed = view.replace("true", "false").replace("720", "0")
            self.assertIsNone(ax.viewport_frame(closed, turn, editing=False))
            self.assertEqual(ax.viewport_frame(closed + "\n" + FRAME, turn, editing=False), 0)
            log = "\n".join((EDITOR, view, FRAME))
            self.assertEqual(ax.service_result(OUTPUT, log, turn), 720)
            self.assertRaises(ValueError, ax.service_result, OUTPUT, log, 4 - turn)
            for invalid in (view.replace("true", "false"), view.replace("720", "0"),
                            view.replace("720", "60"), view.replace("720", "990"),
                            view.replace("2400", "800"), VIEWPORT, closed):
                self.assertRaises(ValueError, ax.service_result, OUTPUT,
                                  log + "\n" + invalid + "\n" + FRAME, turn)
            self.assertRaises(ValueError, ax.service_result, OUTPUT, log + "\n" + view, turn)

    def test_floating_cannot_substitute_for_docked(self):
        result = OUTPUT.replace("AX_SERVICE_OK", "AX_FLOATING_ACTIONS_OK")
        view = (VIEWPORT.replace("1080, height=2400", "2400, height=1080")
                .replace("rotation=0", "rotation=3"))
        floating = view.replace("720", "0")
        log = "\n".join((EDITOR, floating, FRAME))
        self.assertEqual(ax.service_result(result, log, 3, floating=True), 0)
        self.assertRaises(ValueError, ax.service_result, OUTPUT, log, 3)
        self.assertRaises(ValueError, ax.service_result, result, log, 3)
        self.assertRaises(ValueError, ax.service_result, OUTPUT, log, 3, floating=True)
        for invalid in (log.replace("true", "false"), log.replace("rotation=3", "rotation=1"),
                        log.replace(floating, view), log.replace(FRAME, ""), log + "\n" + view,
                        log + "\neditor session=0", log + "\nAX action refused"):
            self.assertRaises(ValueError, ax.service_result, result, invalid, 3, floating=True)
        self.assertIsNone(ax.viewport_frame(log, 3, editing=True))
        self.assertIsNone(ax.viewport_frame(log + "\n" + view, 3, editing=True))
        transition = "\n".join((log, view, FRAME))
        self.assertEqual(ax.viewport_frame(transition, 3, editing=True), 720)
        self.assertRaises(ValueError, ax.service_result, result, transition, 3, floating=True)

    def test_rejects_partial_or_failed_instrumentation(self):
        for output in (
            RESULT, CODE, OUTPUT.replace("AX_SERVICE_OK", "AX_SERVICE_OKAY"),
            OUTPUT.replace("-1", "-10"), "echo " + OUTPUT,
            OUTPUT + "INSTRUMENTATION_FAILED: process crashed\n",
            OUTPUT + "INSTRUMENTATION_RESULT: failed=editor focus\n",
        ):
            with self.subTest(output=output):
                self.assertRaises(ValueError, ax.service_result, output, SERVICE_LOG)

    def test_failures_invalidate_otherwise_good_logs(self):
        for failure in ("AX action refused", FRAME.replace("ACCEPTED", "FATAL")):
            with self.subTest(failure=failure):
                log = f"{ACTIVE}\n{SNAPSHOT}\n{INACTIVE}\n{failure}"
                self.assertRaises(ValueError, ax.publication, log)
                self.assertRaises(
                    ValueError, ax.service_result, OUTPUT, SERVICE_LOG + "\n" + failure
                )

    def test_tree_counts_only_visible_clickable_app_controls(self):
        foreign = (FIELDS[0] + BUTTON).replace(PACKAGE, PACKAGE + ".other")
        ax.tree(dump(HEADING, *FIELDS, BUTTON, foreign))
        hidden = HEADING.replace("/>", ' visible-to-user="false"/>')
        cases = {
            "wrong title": (HEADING.replace("今日清单", "昨日清单"), *FIELDS, BUTTON),
            "title in field": (node("EditText", "今日清单"), *FIELDS[1:], BUTTON),
            "hidden heading": (hidden, *FIELDS, BUTTON),
            "empty bounds": (HEADING.replace("[300,80]", "[10,80]"), *FIELDS, BUTTON),
            "foreign heading": (HEADING.replace(PACKAGE, PACKAGE + ".other"), *FIELDS, BUTTON),
            "foreign field": (HEADING, *FIELDS[1:], BUTTON, foreign),
            "foreign button": (HEADING, *FIELDS, foreign),
            "extra button": (HEADING, *FIELDS, BUTTON, BUTTON),
            "extra field": (HEADING, *FIELDS, FIELDS[0], BUTTON),
            "inert field": (HEADING, *FIELDS[1:], FIELDS[0].replace("true", "false"), BUTTON),
            "inert button": (HEADING, *FIELDS, BUTTON.replace("true", "false")),
        }
        for name, nodes in cases.items():
            with self.subTest(case=name):
                self.assertRaises(ValueError, ax.tree, dump(*nodes))

    def test_landscape_does_not_count_as_portrait_even_when_all_fields_fit(self):
        xml = dump(HEADING, *FIELDS, BUTTON)
        for rotation in (1, 3):
            self.assertRaises(ValueError, ax.tree, xml.replace('rotation="0"', f'rotation="{rotation}"'))

    def test_errors_do_not_echo_field_names_values_or_raw_evidence(self):
        field = FIELDS[0].replace("/>", ' resource-id="private-name" hint="随手记"/>')
        malformed = dump(HEADING, field, *FIELDS[1:], BUTTON) + "private-raw"
        failed = "INSTRUMENTATION_RESULT: failed=private-raw"
        cases = {
            "missing nodes": lambda: ax.tree(dump(HEADING, field)),
            "malformed XML": lambda: ax.tree(malformed),
            "publication": lambda: ax.publication("private-raw AX action refused"),
            "instrumentation": lambda: ax.service_result(failed, SERVICE_LOG),
            "keyboard": lambda: ax.service_result(OUTPUT, "private-raw"),
        }
        for name, check in cases.items():
            with self.subTest(case=name):
                with self.assertRaises(ValueError) as error:
                    check()
                for secret in ("private-name", "随手记", "private-value", "今日清单", "private-raw"):
                    self.assertNotIn(secret, str(error.exception))


if __name__ == "__main__":
    unittest.main()
