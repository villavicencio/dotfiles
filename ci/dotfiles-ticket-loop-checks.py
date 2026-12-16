"""Offline fixture checks. No Orca, GitHub or Linear writes."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "helpers"))
import dotfiles_ticket_loop as loop

KEY = "VIL-1"
GRANT = dict(updatedAt="now", number=1, uid="one", version=1)
CONFIG = dict(tickets={KEY: GRANT}, project="dot", bot="infra", home="home", repo="repo")
ITEM = dict(status="planned", version=1, links=[dict(kind="url", ref=loop.LINK + KEY)],
            doneMeans=f"{KEY} Done and its Dotfiles PR merged")
ROW = dict(identifier=KEY, updatedAt="now", id="one", state=dict(name="Todo"),
           labels=[dict(name="groomed")], estimate=2, description="## Done means\nProof",
           project=dict(id="dot", name="Dotfiles"), team=dict(key="VIL"),
           assignee=None, priority=2, createdAt="before")


class Checks(unittest.TestCase):
    def setUp(self):
        self.view = dict(ready={KEY: "now"}, busy=[], prs=[], active=[], alerts=[], todo=3)
        self.log = dict(current=None, used=[], sent=[], low=False)
        self.workers = {}
        mock = patch.object(loop, "item", return_value=ITEM)
        self.item = mock.start()
        self.addCleanup(mock.stop)

    def plan(self, **values):
        return loop.plan(CONFIG, self.log, dict(self.view, **values), self.workers)[0]

    def test_serial(self):
        self.assertEqual(self.plan(), "start")
        for field in ("busy", "prs", "active"):
            self.assertEqual(self.plan(**{field: ["other"]}), "hold")
        self.assertEqual(self.plan(ready={KEY: "changed"}), "hold")
        self.log["used"].append(KEY)
        self.assertEqual(self.plan(), "hold")
        self.log["pending"] = ["start", KEY]
        self.assertEqual(self.plan(alerts=[KEY]), "hold")

    def test_filters(self):
        for change in (dict(estimate=5), dict(state=dict(name="Backlog")),
                       dict(labels=[dict(name="someday")] + ROW["labels"]),
                       dict(assignee="someone"), dict(description="unclear"),
                       dict(description="## Done means\n\n## Scope\nWork")):
            self.assertFalse(loop.eligible(dict(ROW, **change)))
        edge = dict(relationship="blockedBy", relatedIssue=dict(identifier="VIL-2"))
        with patch.object(loop, "issue", return_value=dict(issue=ROW, relations=[edge])):
            self.assertFalse(loop.unblocked(ROW))
            with self.assertRaises(ValueError):
                loop.unblocked(dict(ROW, updatedAt="old"))

    def snapshot(self, rows):
        def page(field, values):
            return dict({field: values}, truncated=False, meta=dict(
                partial=False, workspaceErrors=[], hasMore=False, returned=len(values),
                workspaceId="ws"))

        repo = dict(id="repo", displayName="dotfiles", kind="git",
                    path=str(Path.home() / "Projects/Personal/dotfiles"))
        project = dict(ROW["project"], workspaceId="ws", workspaceName="Villavicencio",
                       teams=[ROW["team"]])
        pilot = dict(ROW, identifier=loop.PILOT, id="pilot", state=dict(name="In Progress"))
        with patch.object(loop, "orca", side_effect=[dict(repos=[repo]),
                page("projects", [project]), page("issues", rows)]), \
                patch.object(loop, "issue", return_value=dict(
                    issue=pilot, meta=dict(resolved=dict(workspaceId="ws")))), \
                patch.object(loop, "unblocked", return_value=True), \
                patch.object(loop, "inventory", return_value={}), patch.object(loop, "read", return_value=[]):
            return loop.snapshot(dict(CONFIG, workspace="ws"))[0]

    def test_ranking(self):
        rows = [dict(ROW, identifier=f"VIL-{n}", priority=n) for n in (0, 3, 1)]
        self.assertEqual(list(self.snapshot(rows)["ready"]), ["VIL-1", "VIL-3", "VIL-0"])

    def test_pilot_exemption(self):
        pilot = dict(ROW, identifier=loop.PILOT, id="pilot", state=dict(name="In Progress"))
        rows = [pilot, ROW, dict(ROW, identifier="VIL-2"), dict(ROW, identifier="VIL-3")]
        self.assertEqual(self.plan(**self.snapshot(rows)), "start")
        self.assertEqual(self.plan(**self.snapshot(rows + [dict(
            ROW, identifier="VIL-4", state=dict(name="In Review"))])), "hold")
        with self.assertRaises(ValueError):
            self.snapshot([dict(pilot, id="wrong")])

    def test_empty(self):
        self.assertEqual(self.plan(**self.snapshot([])), "groom")
        self.log["low"] = True
        self.assertEqual(self.plan(todo=0, ready={}), "hold")
        self.plan(todo=3)
        self.assertEqual(self.plan(todo=0), "groom")

    def test_alerts(self):
        self.assertEqual(self.plan(todo=2), "groom")
        self.assertEqual(self.plan(alerts=[KEY]), "wake")
        self.log["sent"].append(KEY)
        self.assertEqual(self.plan(alerts=[KEY], ready={}), "hold")

        self.plan(ready={})
        self.assertEqual(self.plan(alerts=[KEY]), "wake")
        self.log.update(current=KEY, dispatch="ctx_one", sent=["ctx_one question"])
        self.workers["ctx_one"] = dict(dispatchStatus="dispatched")
        with patch.object(loop, "finish", return_value=("hold", "Lead active")):
            self.assertEqual(self.plan(alerts=["ctx_one question"]), "hold")
            self.assertEqual(self.plan(alerts=["ctx_one stuck"]), "wake")

    def test_scope(self):
        with patch.object(loop, "orca", return_value=dict(scope=dict(source="bound"))):
            with self.assertRaises(ValueError):
                loop.inventory("repo")

    def test_finish(self):
        self.log.update(current=KEY, dispatch="lead")
        self.workers["lead"] = dict(dispatchStatus="completed", terminalState="released",
                                    projection=dict(outcome="succeeded"))
        link = dict(kind="dispatch", ref="lead", state="completed", startedAt=1, settledAt=2,
                    report=dict(subject=KEY + " ready PR 2"))
        self.item.return_value = dict(ITEM, status="in_progress", links=ITEM["links"] + [link])
        empty = self.snapshot([])
        pr = dict(body="Fixes VIL-1", state="MERGED", mergedAt="2026-01-01T00:00:00Z", baseRefName="master",
                  headRefName="fix/vil-1-test", isCrossRepository=False)
        with patch.object(loop, "issue", return_value=dict(issue=dict(
                ROW, state=dict(name="Done")))) as detail, patch.object(loop, "read", return_value=pr):
            self.assertEqual(self.plan(**empty), "close")
            for body in ("Refs VIL-1", "Fixes VIL-10", "Fixes VIL-1\nRefs VIL-1",
                         "Fixes VIL-1\nFixes VIL-2", "", "```\nFixes VIL-1\n```"):
                pr["body"] = body
                self.assertEqual(self.plan(), "hold")
            pr["body"] = "Fixes VIL-1"
            pr["state"] = "OPEN"
            with self.assertRaises(ValueError):
                self.plan()
            detail.return_value["issue"]["state"]["name"] = "In Review"
            link["report"]["subject"] = KEY + " parked after fix round"
            self.assertEqual(self.plan(), "wake")
            self.item.return_value["links"].append(link)
            with self.assertRaises(ValueError):
                self.plan()

    def test_done_park_wakes_once_and_keeps_item(self):
        self.log.update(current=KEY, dispatch="lead")
        self.workers["lead"] = dict(dispatchStatus="completed", terminalState="released",
                                    projection=dict(outcome="succeeded"))
        subject = KEY + " parked after fix round"
        link = dict(kind="dispatch", ref="lead", state="completed", settledAt=2,
                    report=dict(subject=subject))
        self.item.return_value = dict(ITEM, status="in_progress", links=ITEM["links"] + [link])
        with patch.object(loop, "issue", return_value=dict(issue=dict(ROW, state=dict(name="Done")))), \
                patch.object(loop, "snapshot", return_value=(self.view, self.workers)), \
                patch.object(loop, "authorize"), patch.object(loop, "save"), \
                patch.object(loop, "orca") as write:
            for slot in range(2):
                loop.tick(CONFIG, self.log, slot)
            write.assert_called_once()
            self.assertEqual(write.call_args.args[:2], ("orchestration", "send"))
            self.assertIn(subject, write.call_args.args[-1])
            self.assertEqual(self.log["current"], KEY)
            self.assertEqual(self.plan(), "hold")

    def test_new_window_preview(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.object(loop, "snapshot", return_value=(dict(self.view, todo=0, ready={}), {})), \
                patch.object(loop, "apply") as apply, patch.object(loop.time, "time", return_value=2), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), patch("builtins.print") as output:
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=0, end=86400, enabled=True)))
            loop.save(dict(self.log, window=-86400, completed=[-86399], low=True, sent=["old"]))
            state = Path(tmp) / "ledger.json"
            before = state.read_bytes()
            with patch.object(loop, "save") as save:
                loop.run(False)
                save.assert_not_called()
                apply.assert_not_called()
            self.assertEqual(state.read_bytes(), before)
            loop.run(True)
            self.assertEqual([json.loads(c.args[0])["action"] for c in output.call_args_list],
                             [["groom", "low queue"]] * 2)

    def test_cancel_after_final_reads(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop, "orca") as write, patch.object(loop.time, "time") as clock:
            policy = Path(tmp) / "activation.json"
            config = dict(CONFIG, start=0, end=86400, enabled=True, pilot={})
            policy.write_text(json.dumps(config))
            clock.return_value = 86399
            close = ("close", KEY, "lead", "2", 1)

            def expire(*args):
                clock.return_value = 86400
                return close

            def disable(*args):
                policy.write_text(json.dumps(dict(config, enabled=False)))
                return dict(status="in_progress", number=1, links=[dict(ref=loop.LINK + loop.PILOT)])

            with patch.object(loop, "finish", side_effect=expire), self.assertRaises(ValueError):
                loop.apply(config, close, {}, self.log, 287)
            clock.return_value = 86399
            self.item.side_effect = disable
            with self.assertRaises(ValueError):
                loop.apply(config, ("groom", "low"), {}, self.log, 287)
            write.assert_not_called()
            self.assertIsNone(json.loads((Path(tmp) / "ledger.json").read_text())["pending"])

    def test_anchored_restart(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop.time, "time") as clock, patch.object(loop.time, "sleep") as sleep, \
                patch.object(loop, "tick") as tick:
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=0, end=86400, enabled=True)))
            loop.save(self.log)
            clock.return_value = 2
            loop.run(True)
            self.assertEqual(tick.call_args.args[-1], 0)
            clock.return_value = 601
            with self.assertRaisesRegex(ValueError, "missed slot"):
                loop.run(True, True)
            tick.assert_called_once()
            clock.return_value = 321
            sleep.side_effect = InterruptedError
            with self.assertRaises(InterruptedError):
                loop.run(True, True)
            sleep.assert_called_once_with(279)
            self.assertEqual(tick.call_args.args[-1], 1)
            sleep.side_effect = lambda delay: setattr(clock, "return_value", clock.return_value + delay)
            with patch.object(loop, "save"):
                loop.run(True, True)
            self.assertEqual([c.args[-1] for c in tick.call_args_list], list(range(288)))
            self.assertEqual(clock.return_value, 86100)

    def test_changed_second_read(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.object(loop, "snapshot", side_effect=[(self.view, {}),
                             (dict(self.view, busy=["new"]), {})]), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop, "apply") as write:
            now = loop.time.time()
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=now, end=now+86400, enabled=True)))
            loop.save(self.log)
            with self.assertRaises(ValueError):
                loop.run(True)
            write.assert_not_called()

    def test_uncertain_write(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.object(loop, "snapshot", return_value=(self.view, {})), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop, "orca", side_effect=TimeoutError) as write:
            now = loop.time.time()
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=now, end=now+86400, enabled=True)))
            loop.save(self.log)
            loop.run(False)
            write.assert_not_called()
            with self.assertRaises(TimeoutError):
                loop.run(True)
            with self.assertRaises(ValueError):
                loop.run(True)
            write.assert_called_once()


if __name__ == "__main__":
    unittest.main()
