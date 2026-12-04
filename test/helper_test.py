#!/usr/bin/env python3
"""Unit tests for bin/omarclone's pure parts. Run: python3 -I test/helper_test.py"""
import importlib.machinery
import importlib.util
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "bin", "omarclone")

loader = importlib.machinery.SourceFileLoader("omarclone", HELPER)
spec = importlib.util.spec_from_loader("omarclone", loader)
oc = importlib.util.module_from_spec(spec)
loader.exec_module(oc)


def remote(**over):
    base = {"mountable": True, "enabled": True, "daemon": True, "mounted": True, "responsive": True,
            "signin": False, "mountError": "", "erroredFiles": 0, "lastError": "", "failures": 0,
            "uploadsInProgress": 0, "uploadsQueued": 0}
    base.update(over)
    return base


class Classify(unittest.TestCase):
    def state(self, **over):
        return oc.classify(remote(**over), oc.load_signatures())

    def test_states(self):
        self.assertEqual(self.state(), "mounted")
        self.assertEqual(self.state(mountable=False), "unmountable")
        self.assertEqual(self.state(enabled=False), "unmounted")
        self.assertEqual(self.state(signin=True), "signin")
        self.assertEqual(self.state(daemon=False), "stopped")
        self.assertEqual(self.state(mounted=False), "starting")
        self.assertEqual(self.state(mounted=False, mountError="boom"), "mount-failed")
        self.assertEqual(self.state(responsive=False), "not-responding")
        self.assertEqual(self.state(erroredFiles=2), "upload-failing")
        self.assertEqual(self.state(lastError="timeout", failures=1), "unreachable")
        self.assertEqual(self.state(uploadsQueued=3), "uploading")

    def test_signin_outranks_everything_but_unmounted(self):
        self.assertEqual(self.state(signin=True, daemon=False, responsive=False), "signin")
        self.assertEqual(self.state(signin=True, enabled=False), "unmounted")


class Signatures(unittest.TestCase):
    def test_known_backend_messages(self):
        sigs = oc.load_signatures()
        for text in [
            "trust token expired, please reauth",                                   # iclouddrive
            'missing icloud trust token: try refreshing it with "rclone config reconnect icloud:"',
            "sign in failed: incorrect username or password",                       # iclouddrive
            'oauth2: cannot fetch token: 400 Bad Request Response: {"error": "invalid_grant"}',
            "couldn't fetch token: unauthorized_client",
            "requestPCS(iclouddrive): timed out waiting for device approval",
        ]:
            self.assertTrue(oc.is_signin_error(text, sigs), text)

    def test_ordinary_errors_are_not_signin(self):
        sigs = oc.load_signatures()
        for text in ["dial tcp: lookup api.example: no such host", "context deadline exceeded", "file not found", ""]:
            self.assertFalse(oc.is_signin_error(text, sigs), text)


class Names(unittest.TestCase):
    def test_valid(self):
        for ok in ["iCloud", "gdrive", "work drive", "s3-backup", "a.b", "me@x"]:
            self.assertTrue(oc.valid_name(ok), ok)
        for bad in ["", "-x", " x", "a/b", "..", "a..b", "x:y", "x" * 65, "<img>"]:
            self.assertFalse(oc.valid_name(bad), bad)


class Config(unittest.TestCase):
    def test_mount_root_never_home_or_slash(self):
        self.assertEqual(oc.mount_root({"mountRoot": "/"}), os.path.join(oc.HOME, "Cloud"))
        self.assertEqual(oc.mount_root({"mountRoot": "~"}), os.path.join(oc.HOME, "Cloud"))
        self.assertEqual(oc.mount_root({"mountRoot": "~/Cloud"}), os.path.join(oc.HOME, "Cloud"))

    def test_load_config_drops_bad_entries(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "config.json")
            with open(path, "w") as fh:
                json.dump({"mountRoot": "~/Cloud", "mounts": {
                    "good": {"enabled": True, "folder": "Good"},
                    "../evil": {"enabled": True},
                    "x": {"enabled": True, "folder": "../../etc"},
                    "y": "nope"}}, fh)
            old = oc.CONFIG_FILE
            oc.CONFIG_FILE = path
            try:
                cfg = oc.load_config()
            finally:
                oc.CONFIG_FILE = old
        self.assertEqual(sorted(cfg["mounts"]), ["good", "x"])
        self.assertEqual(cfg["mounts"]["good"]["folder"], "Good")
        self.assertEqual(cfg["mounts"]["x"]["folder"], "x")


class RcSafety(unittest.TestCase):
    def test_rc_rejects_odd_commands(self):
        for bad in ["", "../x", "config", "config/dump; rm", "/config/dump"]:
            with self.assertRaises(oc.Fail):
                oc.rc(bad)

    def test_raw_rc_allowlist(self):
        self.assertNotIn("config/dump", oc.RC_ALLOWED)
        self.assertNotIn("config/get", oc.RC_ALLOWED)
        self.assertNotIn("core/command", oc.RC_ALLOWED)
        self.assertNotIn("operations/deletefile", oc.RC_ALLOWED)

    def test_no_param_commands_never_read_stdin(self):
        self.assertTrue(oc.RC_NO_PARAMS <= oc.RC_ALLOWED)
        for command in ("config/create", "config/update", "config/providers"):
            self.assertNotIn(command, oc.RC_NO_PARAMS)

    def test_slim_providers_drops_hidden(self):
        data = {"providers": [
            {"Name": "iclouddrive", "Description": "iCloud Drive", "Options": [
                {"Name": "apple_id", "Required": True},
                {"Name": "trust_token", "Hide": 3},
                {"Name": "password", "IsPassword": True}]},
            {"Name": "tardigrade", "Hide": True, "Options": []}]}
        out = oc.slim_providers(data)["providers"]
        self.assertEqual([p["Name"] for p in out], ["iclouddrive"])
        self.assertEqual([o["Name"] for o in out[0]["Options"]], ["apple_id", "password"])


if __name__ == "__main__":
    unittest.main(verbosity=1)
