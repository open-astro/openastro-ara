import importlib.util
import json
import pathlib
import unittest

SPEC = importlib.util.spec_from_file_location(
    "generate_ws_events_dart", pathlib.Path(__file__).resolve().parent.parent / "generate-ws-events-dart.py")
mod = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(mod)


class Render(unittest.TestCase):
    def test_names_become_lower_camel_constants(self):
        text = mod.render('{"events":[{"name":"GuiderStep","type":"guider.step"}]}')
        self.assertIn("static const String guiderStep = 'guider.step';", text)


    def test_a_declaration_past_80_columns_wraps_like_dart_format(self):
        text = mod.render('{"events":[{"name":"FilterWheelManualSwap","type":"equipment.filter_wheel.manual_swap"}]}')
        self.assertIn("static const String filterWheelManualSwap =\n      'equipment.filter_wheel.manual_swap';", text)


class Payload(unittest.TestCase):
    SNAP = ('{"events":[{"name":"CameraExposureFailed","type":"camera.exposure_failed","payload":['
            '{"field":"frame_id","type":"string","nullable":false},'
            '{"field":"exposure_sec","type":"number","nullable":true},'
            '{"field":"elapsed_ms","type":"integer","nullable":false}]}]}')

    def test_a_shaped_event_gets_a_typed_class_with_from_json(self):
        text = mod.render(self.SNAP)
        self.assertIn("final class CameraExposureFailedPayload {", text)
        self.assertIn("required this.frameId,", text)
        self.assertIn("this.exposureSec,\n", text)
        self.assertIn("frameId: json['frame_id'] as String,", text)
        self.assertIn("exposureSec: (json['exposure_sec'] as num?)?.toDouble(),", text)
        self.assertIn("elapsedMs: json['elapsed_ms'] as int,", text)
        self.assertIn("final double? exposureSec;", text)

    def test_an_event_without_a_shape_gets_no_class(self):
        text = mod.render('{"events":[{"name":"GuiderStep","type":"guider.step"}]}')
        self.assertNotIn("class ", text.replace("abstract final class WsEventTypes", ""))


def field(name, kind, nullable=False, **holds):
    return {"field": name, "type": kind, "nullable": nullable, **holds}


def value(kind, nullable=False, **holds):
    return {"type": kind, "nullable": nullable, **holds}


def render(*events):
    return mod.render(json.dumps({"events": [{"name": n, "type": "x.y", "payload": p} for n, p in events]}))


FLIP = {"record": "MeridianFlip", "fields": [field("target", "string", True), field("at_sec", "number")]}


class Compound(unittest.TestCase):
    def test_a_list_reads_each_element(self):
        text = render(("Probe", [
            field("keys", "array", items=value("string")),
            field("rungs", "array", True, items=value("number")),
            field("marks", "array", items=value("integer", True))]))
        self.assertIn("keys: [for (final e in json['keys'] as List<dynamic>) e as String],", text)
        self.assertIn("rungs: json['rungs'] == null ? null : [for (final e in json['rungs'] as List<dynamic>) (e as num).toDouble()],", text)
        self.assertIn("marks: [for (final e in json['marks'] as List<dynamic>) e as int?],", text)
        self.assertIn("  final List<String> keys;", text)
        self.assertIn("  final List<double>? rungs;", text)
        self.assertIn("  final List<int?> marks;", text)

    def test_a_nested_record_gets_its_own_class_once(self):
        text = render(
            ("Progress", [field("flip", "object", True, **FLIP), field("flips", "array", items=value("object", **FLIP))]),
            ("Done", [field("flip", "object", **FLIP)]))
        self.assertEqual(text.count("final class MeridianFlip {"), 1)
        self.assertIn("target: json['target'] as String?,", text)
        self.assertIn("flip: json['flip'] == null ? null : MeridianFlip.fromJson(json['flip'] as Map<String, dynamic>),", text)
        self.assertIn("flips: [for (final e in json['flips'] as List<dynamic>) MeridianFlip.fromJson(e as Map<String, dynamic>)],", text)
        self.assertIn("flip: MeridianFlip.fromJson(json['flip'] as Map<String, dynamic>),", text)
        self.assertIn("  final MeridianFlip? flip;", text)
        self.assertIn("  final List<MeridianFlip> flips;", text)

    def test_a_map_reads_each_value_and_a_list_can_sit_in_it(self):
        text = render(("Counts", [
            field("stars", "map", values=value("integer")),
            field("frames", "map", values=value("array", items=value("string")))]))
        self.assertIn("stars: {for (final e in (json['stars'] as Map<String, dynamic>).entries) e.key: e.value as int},", text)
        self.assertIn("frames: {for (final e in (json['frames'] as Map<String, dynamic>).entries) "
                      "e.key: [for (final e1 in e.value as List<dynamic>) e1 as String]},", text)
        self.assertIn("  final Map<String, int> stars;", text)

    def test_two_shapes_under_one_class_name_are_refused(self):
        other = {"record": "MeridianFlip", "fields": [field("target", "string")]}
        with self.assertRaisesRegex(ValueError, "MeridianFlip"):
            render(("A", [field("flip", "object", **FLIP)]), ("B", [field("flip", "object", **other)]))
        with self.assertRaisesRegex(ValueError, "APayload"):
            render(("A", [field("flip", "object", record="APayload", fields=[field("x", "string")])]))


class Drift(unittest.TestCase):
    def test_committed_dart_file_matches_the_snapshot(self):
        self.assertEqual(mod.main(["--check"]), 0, "run scripts/generate-ws-events-dart.py")


if __name__ == "__main__":
    unittest.main()
