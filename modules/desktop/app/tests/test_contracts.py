import json
import unittest

import fakes
from ephemeral_desktop import contracts
from ephemeral_desktop.contracts import Unexpected, Unsupported


def text(data):
    return json.dumps(data)


class Contracts(unittest.TestCase):
    def refuses(self, parse, data):
        with self.assertRaises(Unexpected, msg=data):
            parse(data if isinstance(data, str) else text(data))

    def test_what_isnt_an_answer(self):
        for parse in (contracts.parse_health, contracts.parse_lost, contracts.parse_apps, contracts.parse_path):
            for bad in ("", "not JSON", "[]", "null", "{}", '{"version": 1}', '{"version": "1"}', '{"version": true}', "[" * 100000):
                self.refuses(parse, bad)
            with self.assertRaises(Unsupported):
                parse('{"version": 2}')

    def test_path_fields(self):
        parse = contracts.parse_path
        for name, bad in (
            ("declared_in", 123),
            ("declared_in", ["a", 5]),
            ("declared_in", ["a", None]),
            ("kept_inside", "x"),
            ("kept_inside", [[]]),
            ("unknown_inside", "no"),
            ("link", {}),
            ("mechanism", 5),
            ("inside_declared", True),
            ("mechanism", 0),
            ("link", 644),
            ("type", 1),
            ("backup_coverage", {}),
            ("path", "etc/a"),
            ("path", ""),
            ("path", None),
            ("exists", True),
            ("classification", 5),
            ("backing", []),
            ("keep", "x"),
            ("keep", {"entry": 5}),
            ("mechanism", "\ud800"),
        ):
            self.refuses(parse, fakes.path("/etc/a", **{name: bad}))
        for name, bad in (("configured", "yes"), ("configured", None), ("last_result", {}), ("last_check", False)):
            self.refuses(parse, fakes.path("/etc/a", backup={name: bad}))
        answer = fakes.path("/etc/a")
        answer["paths"].append(answer["paths"][0])
        self.refuses(parse, answer)

    def test_nulls_and_an_older_answer(self):
        facts = {"path": "/etc/a", "exists": "yes", "classification": "ephemeral"}
        answer = contracts.parse_path(text({"version": 1, "backup": {"configured": False}, "paths": [facts]}))
        self.assertEqual(answer.facts.declared_in, ())
        self.assertIsNone(answer.facts.backup_coverage)
        self.assertEqual(answer.facts.refusal(), "unclear")

    def test_an_entry_only_for_whats_plainly_wiped(self):
        def refusal(**more):
            return contracts.parse_path(text(fakes.path("/etc/a", **more))).facts.refusal()

        self.assertIsNone(refusal())
        for why in contracts.REFUSALS:
            self.assertEqual(refusal(keep={"refusal": why, "entry": "x", "list": "files"}), why)
            self.assertTrue(fakes.WORDS("keep." + why))
        entry = {"list": "files", "entry": "x"}
        for more in (
            {"keep": None},
            {"keep": {}},
            {"keep": {"refusal": "sideways"}},
            {"keep": {"list": "sideways", "entry": "x"}},
            {"keep": {"list": "files", "entry": ""}},
            {"exists": "unknown", "keep": entry},
            *({"classification": word, "keep": entry} for word in ("persistent", "mixed", "unverified", "unknown", "sideways")),
        ):
            self.assertEqual(refusal(**more), "unclear", more)

    def test_apps(self):
        parse = contracts.parse_apps
        for name, bad in (
            ("id", "--yes"),
            ("id", "a b"),
            ("id", "a\n"),
            ("id", ""),
            ("id", None),
            ("label", 5),
            ("state", 5),
            ("warn", True),
            ("flatpak", "yes"),
            ("picked", "yes"),
            ("picked", None),
        ):
            self.refuses(parse, fakes.apps(fakes.app("one", **{name: bad})))
        self.refuses(parse, fakes.apps(fakes.app("one"), fakes.app("one")))
        self.refuses(parse, fakes.apps(needs_sudo="no"))
        self.assertEqual(parse(text(fakes.apps(fakes.app("one", state="queued")))).apps[0].state, "unknown")
        self.assertEqual(parse(text(fakes.apps())).apps, ())

    def test_lost_health_kept_snapshots(self):
        self.refuses(contracts.parse_lost, fakes.lost(["/a"], total=0))
        self.refuses(contracts.parse_lost, fakes.lost(["/a", 5]))
        self.refuses(contracts.parse_lost, fakes.lost([], rebuilt_total=-1))
        self.refuses(contracts.parse_lost, fakes.lost([], since={}))
        self.refuses(contracts.parse_lost, fakes.lost([], complete="yes"))
        self.refuses(contracts.parse_lost, fakes.lost(["/a"], unlisted=1))
        self.refuses(contracts.parse_lost, fakes.lost([], unlisted=-1))
        self.refuses(contracts.parse_lost, fakes.lost([], incomplete=5))
        self.assertEqual(contracts.parse_lost(text(fakes.lost(["/a"]))).unlisted, 0)
        self.refuses(contracts.parse_health, fakes.health(fakes.check("ok", "a", hint={})))
        self.refuses(contracts.parse_health, fakes.health(fakes.check("ok", "a", details=["b", None])))
        self.refuses(contracts.parse_kept, {"entries": [{"path": 5}]})
        self.refuses(contracts.parse_snapshots, {"version": 1, "count": 1, "last": 2**60, "booted": 1})
        kept = contracts.parse_kept(text({"entries": [{"path": "/home"}, {"path": "/b", "kind": "file", "declaredIn": ["x"]}, {"path": "/a"}]}))
        self.assertTrue(kept.home)
        self.assertEqual([entry.path for entry in kept.entries], ["/a", "/b"])

    def test_only_ok_passes(self):
        sorted_ = contracts.parse_health(
            text(
                fakes.health(
                    fakes.check("ok", "a"),
                    fakes.check("skipped", "b"),
                    fakes.check("warning", "c", waiting=True),
                    fakes.check("failure", "d", waiting=True),
                )
            )
        ).sorted()
        self.assertEqual({kind: len(found) for kind, found in sorted_.items()}, {"ok": 1, "unknown": 1, "waiting": 1, "failure": 1, "warning": 0})
