import contextlib
import io
import json
import unittest

from summarize_flutter_tests import summarize


class ReporterTests(unittest.TestCase):
    def report(self, *events):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            summarize(json.dumps(event) for event in events)
        return output.getvalue()

    def test_success_has_no_error_annotation(self):
        result = self.report({'type': 'done', 'success': True})
        self.assertIn('Flutter tests success: True', result)
        self.assertNotIn('::error', result)

    def test_failure_retains_test_name_and_escapes_control_characters(self):
        result = self.report(
            {'type': 'testStart', 'test': {'id': 7, 'name': 'RTL 200%'}},
            {'type': 'error', 'testID': 7, 'error': 'expected\r\nactual', 'stackTrace': 'stack'},
            {'type': 'done', 'success': False},
        )
        self.assertIn('RTL 200%25%0Aexpected%0D%0Aactual', result)
        self.assertIn('Flutter tests success: False', result)
        self.assertIn('stack', result)

    def test_widget_exception_is_bounded_and_not_annotated_twice(self):
        result = self.report(
            {'type': 'print', 'testID': 2, 'message': 'EXCEPTION CAUGHT ' + 'x' * 10000},
            {'type': 'error', 'testID': 2, 'error': 'see exception above'},
        )
        annotations = [line for line in result.splitlines() if line.startswith('::error')]
        self.assertEqual(len(annotations), 1)
        self.assertLess(len(annotations[0]), 6100)
        self.assertIn('EXCEPTION CAUGHT', annotations[0])


if __name__ == '__main__':
    unittest.main()
