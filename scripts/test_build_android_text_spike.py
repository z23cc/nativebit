"""Exercise Android text spike result validation offline."""

from copy import deepcopy
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_android_text_spike as build


RESULT_PATH = Path("result.json")


def passing_result(sdk=34):
    return {
        "schema": build.SCHEMA,
        "status": "ok",
        "sdk": sdk,
        "system_fonts": {
            "status": "ok",
            "enumeration": {"status": "ok", "total_faces": 1},
            "matches": [{"failed_iterations_including_first": 0}],
        } if sdk >= 29 else {"status": "below_api_29"},
        "mixed_segments": {
            "status": "ok",
            "failures": [],
            "line_count": 1,
            "kinds": "TCTCTCT",
            "geometry": {"coverage_gaps": 0, "advance_mismatches": 0},
            "tint_classification": {"classifier_mismatches": 0, "missing_ink": 0},
            "hit": {
                "segment_mismatches": 0,
                "offset_mismatches": 0,
                "boundary_roundtrip_failures": 0,
            },
            "planes": {
                "r8_ink_in_color_columns": 0,
                "bgra_ink_outside_color_columns": 0,
                "edge_ink_pixels": 0,
                "chromatic_pixels_by_color_segment": [1, 2, 3],
            },
            "batch": {
                "r8_staged_ink": 10,
                "r8_plane_ink": 10,
                "bgra_staged_ink": 8,
                "bgra_plane_ink": 8,
                "bgra_chromatic_pixels": 6,
                "nonzero_rgb_at_zero_alpha": 0,
                "non_premultiplied_pixels": 0,
            },
            "fonts": {
                "color_glyphs": 3,
                "tintable_glyphs": 16,
                "unknown_font_glyphs": 0,
                "tintable_in_color_font": 0,
                "color_in_text_font": 0,
                "colr_v1_glyphs": 2,
                "files": [
                    {"sfnt": {"colr_version": 1, "tags": ["COLR", "CPAL"]}},
                    {"sfnt": {"colr_version": None, "tags": ["CBDT", "CBLC"]}},
                ],
                "color_records": [
                    {"utf16_start": 8, "file_index": 0, "glyph_id": 9, "paint_format": 1},
                    {"utf16_start": 21, "file_index": 1, "glyph_id": 10, "paint_format": 0},
                    {"utf16_start": 31, "file_index": 0, "glyph_id": 11, "paint_format": 10},
                ],
            } if sdk >= 31 else None,
        },
    }


class ValidateResultTests(unittest.TestCase):
    def test_passes_on_api_34(self):
        summary = build.validate_result(passing_result(), 34, RESULT_PATH)
        self.assertIn("segments=TCTCTCT", summary)
        self.assertIn("colr_v1_glyphs=2", summary)

    def test_passes_without_segment_fonts_before_api_31(self):
        for sdk in (28, 30):
            with self.subTest(sdk=sdk):
                summary = build.validate_result(passing_result(sdk), sdk, RESULT_PATH)
                self.assertIn("colr_v1_glyphs=n/a", summary)

    def test_passes_with_no_colr_v1_glyphs(self):
        result = passing_result()
        fonts = result["mixed_segments"]["fonts"]
        fonts["colr_v1_glyphs"] = 0
        for record in fonts["color_records"]:
            record["paint_format"] = 0
        summary = build.validate_result(result, 34, RESULT_PATH)
        self.assertIn("colr_v1_glyphs=0", summary)

    def test_font_version_alone_cannot_count_a_v1_glyph(self):
        result = passing_result()
        result["mixed_segments"]["fonts"]["color_records"][0]["paint_format"] = 0
        with self.assertRaisesRegex(RuntimeError, "segment font tables"):
            build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_inconsistent_color_glyph_evidence(self):
        for field, value in (("utf16_start", -1), ("utf16_start", None),
                             ("glyph_id", -1), ("glyph_id", 65536), ("file_index", 1),
                             ("file_index", 2), ("paint_format", 33), ("paint_format", True)):
            with self.subTest(field=field, value=value):
                result = passing_result()
                result["mixed_segments"]["fonts"]["color_records"][0][field] = value
                with self.assertRaisesRegex(RuntimeError, "segment font tables"):
                    build.validate_result(result, 34, RESULT_PATH)
        result = passing_result()
        result["mixed_segments"]["fonts"]["color_records"].pop()
        with self.assertRaisesRegex(RuntimeError, "segment font tables"):
            build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_color_glyph_from_face_without_color_tables(self):
        result = passing_result()
        result["mixed_segments"]["fonts"]["files"][1]["sfnt"]["tags"] = ["glyf"]
        with self.assertRaisesRegex(RuntimeError, "segment font tables"):
            build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_invalid_result_header(self):
        valid = passing_result()
        for field, value in (("schema", 1), ("schema", 2), ("status", "error"), ("sdk", 33)):
            with self.subTest(field=field):
                result = deepcopy(valid)
                result[field] = value
                with self.assertRaisesRegex(RuntimeError, "Invalid or failed benchmark result"):
                    build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_failed_font_match_on_api_29(self):
        result = passing_result(29)
        result["system_fonts"]["matches"][0]["failed_iterations_including_first"] = 1
        with self.assertRaisesRegex(RuntimeError, "font probe did not complete"):
            build.validate_result(result, 29, RESULT_PATH)

    def test_rejects_unexpected_font_status_below_api_29(self):
        result = passing_result(28)
        result["system_fonts"]["status"] = "ok"
        with self.assertRaisesRegex(RuntimeError, "Unexpected font API result on API 28"):
            build.validate_result(result, 28, RESULT_PATH)

    def test_rejects_each_nonzero_mixed_segment_counter(self):
        valid = passing_result()
        counters = {
            "geometry": ("coverage_gaps", "advance_mismatches"),
            "tint_classification": ("classifier_mismatches", "missing_ink"),
            "hit": ("segment_mismatches", "offset_mismatches", "boundary_roundtrip_failures"),
            "planes": ("r8_ink_in_color_columns", "bgra_ink_outside_color_columns", "edge_ink_pixels"),
            "batch": ("nonzero_rgb_at_zero_alpha", "non_premultiplied_pixels"),
        }
        for group, fields in counters.items():
            for field in fields:
                with self.subTest(field=field):
                    result = deepcopy(valid)
                    result["mixed_segments"][group][field] = 1
                    with self.assertRaisesRegex(RuntimeError, f"{field}=1"):
                        build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_invalid_mixed_segment_metadata(self):
        valid = passing_result()
        for field, value in (
            ("status", "error"), ("kinds", "TCT"), ("line_count", 2), ("failures", ["failed"]),
        ):
            with self.subTest(field=field):
                result = deepcopy(valid)
                result["mixed_segments"][field] = value
                with self.assertRaisesRegex(RuntimeError, "Mixed segment probe failed"):
                    build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_mismatched_or_empty_plane_ink(self):
        valid = passing_result()
        for changes in (
            {"r8_staged_ink": 9},
            {"bgra_staged_ink": 7},
            {"r8_staged_ink": 0, "r8_plane_ink": 0},
            {"bgra_chromatic_pixels": 0},
        ):
            with self.subTest(changes=changes):
                result = deepcopy(valid)
                result["mixed_segments"]["batch"].update(changes)
                with self.assertRaisesRegex(RuntimeError, "staged ink does not match"):
                    build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_color_segment_without_chromatic_pixels(self):
        result = passing_result()
        result["mixed_segments"]["planes"]["chromatic_pixels_by_color_segment"][1] = 0
        with self.assertRaisesRegex(RuntimeError, "staged ink does not match"):
            build.validate_result(result, 34, RESULT_PATH)

    def test_rejects_missing_segment_fonts_on_api_31(self):
        result = passing_result(31)
        result["mixed_segments"]["fonts"] = None
        with self.assertRaisesRegex(RuntimeError, "segment font tables"):
            build.validate_result(result, 31, RESULT_PATH)

    def test_rejects_invalid_segment_font_counts_on_api_31(self):
        valid = passing_result(31)
        for field, value in (
            ("tintable_in_color_font", 1), ("color_in_text_font", 1), ("color_glyphs", 0),
            ("tintable_glyphs", 0), ("unknown_font_glyphs", 1),
        ):
            with self.subTest(field=field):
                result = deepcopy(valid)
                result["mixed_segments"]["fonts"][field] = value
                with self.assertRaisesRegex(RuntimeError, "segment font tables"):
                    build.validate_result(result, 31, RESULT_PATH)


if __name__ == "__main__":
    unittest.main()
