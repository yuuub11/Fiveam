"""Unit test of the track logic in play_track.py (no network, no Google
libraries). Run: python -m unittest tool/test_play_track.py"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import play_track as pt  # noqa: E402


class FakeCall:
    def __init__(self, log, name, result=None):
        self.log, self.name, self.result = log, name, result

    def execute(self):
        self.log.append(self.name)
        return self.result


class FakeTracks:
    def __init__(self, svc):
        self.svc = svc

    def get(self, **kw):
        return FakeCall(self.svc.log, "tracks.get",
                        {"releases": self.svc.production})

    def update(self, **kw):
        self.svc.sent = kw["body"]
        return FakeCall(self.svc.log, f"tracks.update:{kw['track']}")


class FakeEdits:
    def __init__(self, svc):
        self.svc = svc

    def insert(self, **kw):
        return FakeCall(self.svc.log, "insert", {"id": "e1"})

    def tracks(self):
        return FakeTracks(self.svc)

    def commit(self, **kw):
        return FakeCall(self.svc.log, "commit")


class FakeService:
    def __init__(self, production=None):
        self.log, self.sent = [], None
        self.production = production or []

    def edits(self):
        return FakeEdits(self)


DONE = {"versionCodes": ["10"], "status": "completed"}


class TrackLogic(unittest.TestCase):
    def test_promote_10_percent(self):
        svc = FakeService()
        pt.cmd_promote(svc, "12", 0.1)
        self.assertEqual(svc.sent["releases"], [
            {"versionCodes": ["12"], "status": "inProgress",
             "userFraction": 0.1}])
        self.assertEqual(svc.log,
                         ["insert", "tracks.get", "tracks.update:production",
                          "commit"])

    def test_promote_10_percent_keeps_the_completed_release(self):
        staged = {"versionCodes": ["11"], "status": "inProgress",
                  "userFraction": 0.1}
        svc = FakeService([DONE, staged])
        pt.cmd_promote(svc, "12", 0.1)
        self.assertEqual(svc.sent["releases"], [
            DONE, {"versionCodes": ["12"], "status": "inProgress",
                   "userFraction": 0.1}])

    def test_promote_100_percent_completes(self):
        svc = FakeService()
        pt.cmd_promote(svc, "12", 1.0)
        self.assertEqual(svc.sent["releases"],
                         [{"versionCodes": ["12"], "status": "completed"}])

    def test_rollout_to_50_keeps_completed_release(self):
        staged = {"versionCodes": ["12"], "status": "inProgress",
                  "userFraction": 0.1}
        svc = FakeService([DONE, staged])
        pt.cmd_change(svc, "rollout", 0.5)
        self.assertEqual(svc.sent["releases"], [DONE, {
            "versionCodes": ["12"], "status": "inProgress",
            "userFraction": 0.5}])

    def test_rollout_to_100_completes(self):
        staged = {"versionCodes": ["12"], "status": "inProgress",
                  "userFraction": 0.5}
        out = pt.change_running([DONE, staged], "rollout", 1)
        self.assertEqual(out[1], {"versionCodes": ["12"],
                                  "status": "completed"})

    def test_halt_and_resume(self):
        staged = {"versionCodes": ["12"], "status": "inProgress",
                  "userFraction": 0.1}
        halted = pt.change_running([DONE, staged], "halt")
        self.assertEqual(halted[1]["status"], "halted")
        self.assertEqual(halted[1]["userFraction"], 0.1)
        self.assertEqual(halted[0], DONE)
        resumed = pt.change_running(halted, "resume")
        self.assertEqual(resumed[1]["status"], "inProgress")

    def test_no_staged_release_is_an_error(self):
        with self.assertRaises(SystemExit):
            pt.change_running([DONE], "halt")
        with self.assertRaises(SystemExit):
            pt.change_running([DONE], "resume")

    def test_bad_fraction(self):
        with self.assertRaises(SystemExit):
            pt.production_release("12", 0)

    def test_input_list_is_not_changed(self):
        staged = {"versionCodes": ["12"], "status": "inProgress",
                  "userFraction": 0.1}
        pt.change_running([DONE, staged], "halt")
        self.assertEqual(staged["status"], "inProgress")


if __name__ == "__main__":
    unittest.main()
