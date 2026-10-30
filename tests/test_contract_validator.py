"""Synthetic validator cases, never a substitute for Chromium runtime tests."""

import copy
import base64
import json
import unittest

from run_sdk_contract import ContractFailure, verify_report
from contract_fixture import FAVICON_PNG


URL = "http://127.0.0.1:12345/start"


def event(kind, tab=0, profile=1, **fields):
    return {"type": kind, "tab": tab, "profile": profile, "code": 0, **fields}


def script(request, tab, value):
    return event("script_result", tab, 2 if tab == 4 else 1,
                 request_id=request, json=json.dumps(value))


def report(phase="write"):
    origin = URL.removesuffix("/start")
    personal = {"cookie": "riarc_sdk_profile=personal", "storage": "personal"}
    work = {"cookie": "riarc_sdk_profile=work", "storage": "work"}
    events = [
        event("profile_ready", profile=1), event("profile_ready", profile=2),
        event("native_attached", 3, is_nsview=True, is_hidden=False, frame={"width": 100, "height": 100}),
        event("navigation_finished", 3, url=URL),
        event("navigation_state_changed", 3, url=URL, code=4),
        event("navigation_state_changed", 3, url=URL, code=0),
        event("title_changed", 3, title="Riarc Contract Start"),
        event("navigation_finished", 3, url=origin + "/next"),
        event("navigation_state_changed", 3, url=origin + "/next", code=1),
        event("title_changed", 3, title="Riarc Contract Next"),
        event("navigation_finished", 3, url=URL),
        event("navigation_state_changed", 3, url=URL, code=2),
        event("navigation_finished", 3, url=origin + "/next"),
        event("navigation_state_changed", 3, url=origin + "/next", code=1),
        event("navigation_finished", 4, profile=2, url=URL),
        event("popup_created", 3, related_tab=5),
        event("navigation_finished", 5, url=origin + "/popup"),
        event("title_changed", 5, title="Riarc Fixture Popup"),
        script(1, 3, {"title": "Riarc Contract Next", "href": origin + "/next",
                      "readyState": "complete"}),
    ]
    if phase == "verify":
        events += [script(20, 3, personal), script(21, 4, work),
                   event("profile_persistence", primary_tab=3, secondary_tab=4, passed=True)]
    events += [
        script(10, 3, True),
        script(11, 4, work if phase == "verify" else {"cookie": "", "storage": None}),
        script(12, 4, True), script(13, 3, personal),
        event("profile_isolation", primary_tab=3, secondary_tab=4, passed=True),
        event("app_reopen_requested", profile=0),
        event("open_url_requested", profile=0, url=origin + "/host-request"),
        event("close_probe_submitted", 3, request_id=99),
        event("tab_closed", 3), event("closed_handle_rejected", 3, code=2),
        event("close_barrier_submitted", 5, request_id=100),
        script(100, 5, "complete"), event("close_probe_barrier", 5, closed_tab=3),
        event("tab_closed", 5), event("closed_handle_rejected", 5, code=2),
        event("tab_closed", 4, profile=2),
        event("closed_handle_rejected", 4, profile=2, code=2),
        event("profile_closed", profile=1), event("profile_closed", profile=2),
    ]
    return {"schema_version": 1, "storage_phase": phase,
            "lifecycle": {"client_stop_complete": True},
            "sdk": {"engine": "chromium", "engine_version": "155.0.8059.79",
                    "engine_revision": "original", "api_version": 2}, "events": events}


class ContractValidatorTests(unittest.TestCase):
    def verify(self, value):
        return verify_report(value, "original", URL, storage_phase=value["storage_phase"])

    def test_accepts_complete_write_and_restart_traces(self):
        for phase in ("write", "verify"):
            self.assertEqual(self.verify(report(phase))["api_version"], "2")

    def test_rejects_late_callback_without_client_diagnostic(self):
        value = report()
        value["events"].insert(-2, script(99, 3, "late"))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_navigation_commands_require_history_state_callbacks(self):
        value = report()
        value["events"] = [e for e in value["events"] if e["type"] != "navigation_state_changed"]
        with self.assertRaisesRegex(ContractFailure, "navigation state callbacks"):
            self.verify(value)

    def test_navigation_state_must_match_primary_tab_history(self):
        for mutation in ("wrong_tab", "always_disabled", "wrong_direction", "never_settled", "never_loading"):
            with self.subTest(mutation=mutation):
                value = report()
                for e in value["events"]:
                    if e["type"] != "navigation_state_changed":
                        continue
                    if mutation == "wrong_tab":
                        e["tab"] = 4
                    elif mutation == "always_disabled":
                        e["code"] &= 4
                    elif mutation == "wrong_direction":
                        e["code"] = (e["code"] & 4) | ((e["code"] & 1) << 1) | ((e["code"] & 2) >> 1)
                    elif mutation == "never_settled":
                        e["code"] |= 4
                    else:
                        e["code"] &= ~4
                with self.assertRaisesRegex(ContractFailure, "navigation state callbacks"):
                    self.verify(value)

    def test_rejects_late_navigation_state(self):
        value = report()
        value["events"].insert(-2, event("navigation_state_changed", 3, code=1))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_favicon_capability_requires_actual_png_delivery(self):
        value = report()
        value["sdk"]["capabilities"] = 1 << 6
        with self.assertRaisesRegex(ContractFailure, "without delivering"):
            self.verify(value)
        icon = event("favicon_changed", 3, favicon_png_size=len(FAVICON_PNG),
                     favicon_png_base64=base64.b64encode(FAVICON_PNG).decode())
        value["events"].insert(4, icon)
        self.assertTrue(self.verify(value)["favicon_verified"])
        icon["favicon_png_size"] += 1
        with self.assertRaisesRegex(ContractFailure, "byte count"):
            self.verify(value)

    def test_rejects_late_favicon_without_client_diagnostic(self):
        value = report()
        value["events"].insert(-2, event("favicon_changed", 3, favicon_png_size=0, favicon_png_base64=""))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_rejects_profile_teardown_that_masks_close_probe(self):
        value = report()
        closed = value["events"].pop(-2)
        value["events"].insert(0, closed)
        with self.assertRaisesRegex(ContractFailure, "teardown masked"):
            self.verify(value)

    def test_rejects_isolation_claim_with_shared_storage(self):
        value = report()
        probe = next(e for e in value["events"] if e.get("request_id") == 11)
        probe["json"] = json.dumps({"cookie": "riarc_sdk_profile=personal", "storage": "personal"})
        with self.assertRaisesRegex(ContractFailure, "raw JavaScript values"):
            self.verify(value)

    def test_rejects_persistence_checked_after_writes(self):
        value = report("verify")
        events = value["events"]
        probe = next(e for e in events if e.get("request_id") == 20)
        events.remove(probe)
        last_write = max(i for i, e in enumerate(events) if e.get("request_id") == 12)
        events.insert(last_write + 1, probe)
        with self.assertRaisesRegex(ContractFailure, "after storage was overwritten"):
            self.verify(value)

    def test_rejects_missing_host_entry_forwarding(self):
        value = report()
        value["events"] = [e for e in value["events"] if e["type"] != "open_url_requested"]
        with self.assertRaisesRegex(ContractFailure, "Dock reopen and external URL"):
            self.verify(value)

    def test_rejects_wrong_sdk_api(self):
        value = copy.deepcopy(report())
        value["sdk"]["api_version"] = 1
        with self.assertRaisesRegex(ContractFailure, "SDK API version 2"):
            self.verify(value)

    def test_rejects_attached_but_hidden_content(self):
        value = report()
        attachment = next(e for e in value["events"] if e["type"] == "native_attached")
        attachment["is_hidden"] = True
        with self.assertRaisesRegex(ContractFailure, "visible NSView"):
            self.verify(value)


if __name__ == "__main__":
    unittest.main()
