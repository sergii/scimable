"""Regression tests for the acceptance gate, independent of external tooling."""
import unittest
from check_results import unique_mapping, verify


class GateTest(unittest.TestCase):
    def test_exact_match(self):
        verify({"a": ["FAILED", "ERROR"], "b": ["PASSED", "SUCCESS"]},
               {"a": ["FAILED", "ERROR"], "b": ["PASSED", "SUCCESS"]}, "test")

    def test_new_failure(self):
        with self.assertRaises(ValueError):
            verify({"a": "PASSED"}, {"a": "FAILED"}, "test")

    def test_stale_failure_pin(self):
        with self.assertRaises(ValueError):
            verify({"a": "FAILED"}, {"a": "PASSED"}, "test")

    def test_missing_check(self):
        with self.assertRaises(ValueError):
            verify({"a": "PASSED"}, {}, "test")

    def test_extra_check(self):
        with self.assertRaises(ValueError):
            verify({"a": "PASSED"}, {"a": "PASSED", "b": "PASSED"}, "test")

    def test_duplicate_check(self):
        with self.assertRaises(ValueError):
            unique_mapping([{"id": "a"}, {"id": "a"}], "id", lambda _: True)


if __name__ == "__main__":
    unittest.main()
