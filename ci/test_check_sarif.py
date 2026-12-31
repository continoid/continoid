import unittest
from check_sarif import blocking_findings


def report(score=None, level="warning", results=True):
    properties = {} if score is None else {"security-severity": score}
    return {"runs": [{"tool": {"driver": {"rules": [
        {"id": "test/rule", "properties": properties, "defaultConfiguration": {"level": level}}
    ]}}, "results": [{"ruleId": "test/rule"}] if results else []}]}


class SecurityGateTests(unittest.TestCase):
    def test_clean_report_and_low_severity_pass(self):
        self.assertEqual(blocking_findings(report("9.8", results=False)), [])
        self.assertEqual(blocking_findings(report("6.9")), [])

    def test_high_critical_and_quality_errors_block(self):
        for score in ("7.0", "8.2", "10"):
            self.assertEqual(blocking_findings(report(score)), ["test/rule"])
        self.assertEqual(blocking_findings(report(level="error")), ["test/rule"])

    def test_rule_index_and_result_level(self):
        data = report("8")
        data["runs"][0]["results"] = [{"ruleIndex": 0}]
        self.assertEqual(blocking_findings(data), ["test/rule"])
        data = report()
        data["runs"][0]["results"][0]["level"] = "error"
        self.assertEqual(blocking_findings(data), ["test/rule"])

    def test_incomplete_or_failed_analysis_does_not_pass(self):
        for data in ({}, {"runs": []}, report("NaN"), report("11")):
            with self.assertRaises(ValueError):
                blocking_findings(data)
        data = report(results=False)
        data["runs"][0]["invocations"] = [{"executionSuccessful": False}]
        with self.assertRaises(ValueError):
            blocking_findings(data)

    def test_codeql_query_pack_extension_severity_is_enforced(self):
        data = report("8.2")
        tool = data["runs"][0]["tool"]
        tool["extensions"] = [{"name": "codeql/java-queries", "rules": tool["driver"].pop("rules")}]
        # Severity is not dependent on the optional result-level field.
        self.assertEqual(blocking_findings(data), ["test/rule"])
        data["runs"][0]["results"] = [{"rule": {"index": 0, "toolComponent": {"index": 0}}}]
        self.assertEqual(blocking_findings(data), ["test/rule"])

    def test_null_rule_id_and_bool_index_edge_cases(self):
        data = report("8.5")
        data["runs"][0]["results"] = [{"ruleId": None, "rule": {"id": "test/rule"}}]
        self.assertEqual(blocking_findings(data), ["test/rule"])
        # ruleIndex: False must not match index 0 on a 1-rule report.
        data = report("8.5")
        data["runs"][0]["results"] = [{"ruleId": None, "ruleIndex": False}]
        self.assertEqual(blocking_findings(data), [])
        # ruleIndex: True must not match index 1 on a 2-rule report.
        data = {"runs": [{"tool": {"driver": {"rules": [
            {"id": "test/low", "properties": {"security-severity": "2.0"}, "defaultConfiguration": {"level": "warning"}},
            {"id": "test/high", "properties": {"security-severity": "8.5"}, "defaultConfiguration": {"level": "warning"}},
        ]}}, "results": [{"ruleId": None, "ruleIndex": True}]}]}
        self.assertEqual(blocking_findings(data), [])

    def test_bool_tool_component_index_and_null_level(self):
        # toolComponent.index: False must not select extensions[0].
        data = report("8.5")
        tool = data["runs"][0]["tool"]
        tool["extensions"] = [{"name": "codeql/java-queries", "rules": tool["driver"].pop("rules")}]
        data["runs"][0]["results"] = [{"ruleId": None, "rule": {"index": 0, "toolComponent": {"index": False}}}]
        self.assertEqual(blocking_findings(data), [])
        # level: None falls back to rule defaultConfiguration.level.
        data = report(level="error")
        data["runs"][0]["results"][0]["level"] = None
        self.assertEqual(blocking_findings(data), ["test/rule"])
        data = report(level="warning")
        data["runs"][0]["results"][0]["level"] = None
        self.assertEqual(blocking_findings(data), [])

    def test_duplicate_rule_ids_prefer_driver_over_extension(self):
        data = {"runs": [{"tool": {
            "driver": {"rules": [{"id": "dup/rule", "properties": {"security-severity": "9.0"}, "defaultConfiguration": {"level": "warning"}}]},
            "extensions": [{"name": "ext", "rules": [{"id": "dup/rule", "properties": {"security-severity": "1.0"}, "defaultConfiguration": {"level": "note"}}]}],
        }, "results": [{"ruleId": "dup/rule"}]}]}
        self.assertEqual(blocking_findings(data), ["dup/rule"])
        data = {"runs": [{"tool": {
            "driver": {"rules": [{"id": "dup/rule", "properties": {"security-severity": "1.0"}, "defaultConfiguration": {"level": "note"}}]},
            "extensions": [{"name": "ext", "rules": [{"id": "dup/rule", "properties": {"security-severity": "9.0"}, "defaultConfiguration": {"level": "error"}}]}],
        }, "results": [{"ruleId": "dup/rule"}]}]}
        self.assertEqual(blocking_findings(data), [])

    def test_driver_rule_reference_index_and_null_rule_objects(self):
        data = report("8.5")
        data["runs"][0]["results"] = [{"rule": {"index": 0}}]
        self.assertEqual(blocking_findings(data), ["test/rule"])
        data = {"runs": [{"tool": {"driver": {"rules": [
            {"id": "test/nulls", "properties": None, "defaultConfiguration": None}
        ]}}, "results": [{"ruleId": "test/nulls"}]}]}
        self.assertEqual(blocking_findings(data), [])
        # Invalid toolComponent.index does not fall back to driver ruleIndex.
        data = report("8.5")
        data["runs"][0]["results"] = [{"ruleIndex": 0, "rule": {"index": 0, "toolComponent": {"index": 9}}}]
        self.assertEqual(blocking_findings(data), [])
