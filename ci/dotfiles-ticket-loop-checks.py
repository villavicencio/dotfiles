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
                       dict(assignee="someone"), dict(description="unclear")):
            self.assertFalse(loop.eligible(dict(ROW, **change)))
        edge = dict(relationship="blockedBy", relatedIssue=dict(identifier="VIL-2"))
        with patch.object(loop, "issue", return_value=dict(issue=ROW, relations=[edge])):
            self.assertFalse(loop.unblocked(ROW))
            with self.assertRaises(ValueError):
                loop.unblocked(dict(ROW, updatedAt="old"))

    def test_ranking(self):
        rows = [dict(ROW, identifier=f"VIL-{n}", priority=n) for n in (0, 3, 1)]
        data = dict(issues=rows, truncated=False, meta=dict(
            partial=False, workspaceErrors=[], hasMore=False, returned=3))
        repo = dict(id="repo", displayName="dotfiles", kind="git",
                    path=str(Path.home() / "Projects/Personal/dotfiles"))
        with patch.object(loop, "orca", side_effect=[dict(repos=[repo]), data]), \
                patch.object(loop, "unblocked", return_value=True), \
                patch.object(loop, "inventory", return_value={}), patch.object(loop, "read", return_value=[]):
            self.assertEqual(list(loop.snapshot({})[0]["ready"]), ["VIL-1", "VIL-3", "VIL-0"])

    def test_alerts(self):
        self.assertEqual(self.plan(todo=2), "groom")
        self.assertEqual(self.plan(alerts=[KEY]), "wake")
        self.log["sent"].append(KEY)
        self.assertEqual(self.plan(alerts=[KEY], ready={}), "hold")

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
        pr = dict(state="MERGED", mergedAt="2026-01-01T00:00:00Z", baseRefName="master",
                  headRefName="fix/vil-1-test", isCrossRepository=False)
        with patch.object(loop, "issue", return_value=dict(issue=dict(
                ROW, state=dict(name="Done")))) as detail, patch.object(loop, "read", return_value=pr):
            self.assertEqual(self.plan(), "close")
            pr["state"] = "OPEN"
            with self.assertRaises(ValueError):
                self.plan()
            detail.return_value["issue"]["state"]["name"] = "In Review"
            link["report"]["subject"] = KEY + " parked after fix round"
            self.assertEqual(self.plan(), "wake")
            self.item.return_value["links"].append(link)
            with self.assertRaises(ValueError):
                self.plan()

    def test_changed_second_read(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.object(loop, "snapshot", side_effect=[(self.view, {}),
                             (dict(self.view, busy=["new"]), {})]), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop, "apply") as write:
            now = loop.time.time()
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=now, end=now+60, enabled=True)))
            loop.save(self.log)
            with self.assertRaises(ValueError):
                loop.run(True)
            write.assert_not_called()

    def test_uncertain_write(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(loop, "ROOT", Path(tmp)), \
                patch.object(loop, "snapshot", return_value=(self.view, {})), \
                patch.dict(loop.os.environ, ORCA_AGENT_SESSION_ID="home"), \
                patch.object(loop, "apply", side_effect=TimeoutError) as write:
            now = loop.time.time()
            (Path(tmp) / "activation.json").write_text(json.dumps(
                dict(CONFIG, start=now, end=now+60, enabled=True)))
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
