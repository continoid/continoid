"""Test relay configuration and the STUN health checks."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]


class RelayEntrypointTests(unittest.TestCase):
    def test_zero_quota_and_capacity_are_written_to_the_config(self):
        relay = ROOT / "server" / "relay"
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            turnserver = work / "turnserver"
            turnserver.write_text('#!/bin/sh\n[ "$1" = -c ] && cat "$2"\n')
            turnserver.chmod(0o755)
            entrypoint = (relay / "entrypoint.sh").read_text().replace(
                "/etc/continoid-relay/turnserver.conf.template", '"$TEST_TEMPLATE"'
            ).replace("/run/coturn/turnserver.conf", '"$TEST_CONFIG"')
            env = {**os.environ, "PATH": directory + os.pathsep + os.environ["PATH"],
                   "TEST_TEMPLATE": str(relay / "turnserver.conf.template"), "TEST_CONFIG": str(work / "turnserver.conf"),
                   "TURN_SECRET": "01" * 32, "EXTERNAL_IP": "127.0.0.1", "TOTAL_QUOTA": "0", "BPS_CAPACITY": "0",
                   "LISTEN_PORT": "3478", "MIN_PORT": "61000", "MAX_PORT": "62999", "LISTENING_IP": "", "ALLOWED_PEER_IP": ""}
            result = subprocess.run(["/bin/sh", "-c", entrypoint], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("total-quota=0", result.stdout.splitlines())
            self.assertIn("bps-capacity=0", result.stdout.splitlines())


class RelayHealthcheckTests(unittest.TestCase):
    def test_checks_require_a_stun_binding_response(self):
        with tempfile.TemporaryDirectory() as directory:
            client = Path(directory) / "turnutils_stunclient"
            client.write_text(
                "#!/bin/sh\n"
                '[ "$#" = 3 ] && [ "$1" = -p ] && [ "$2" = "$EXPECTED_PORT" ] && '
                '[ "$3" = "$EXPECTED_IP" ] || exit 2\n'
                '[ "$REPLY" != yes ] || printf "UDP reflexive addr: 127.0.0.1:12345\\n"\n'
            )
            client.chmod(0o755)
            for stack, port, ip in (("local", "3479", "100.64.0.1"), ("relay", "3478", "127.0.0.1")):
                with self.subTest(stack=stack):
                    compose = (ROOT / "server" / stack / "compose.yml").read_text()
                    line = next(line for line in compose.splitlines() if "turnutils_stunclient" in line)
                    kind, command = json.loads(line.split("test:", 1)[1].strip())
                    self.assertEqual(kind, "CMD-SHELL")
                    command = command.replace("$$", "$")
                    env = {**os.environ, "PATH": directory + os.pathsep + os.environ["PATH"],
                           "EXPECTED_PORT": port, "EXPECTED_IP": ip, "REPLY": "yes"}
                    if stack == "local":
                        env.update(LISTEN_PORT=port, LISTENING_IP=ip)
                    else:
                        env.pop("LISTEN_PORT", None)
                        env["LISTENING_IP"] = ""
                    self.assertEqual(subprocess.run(["/bin/sh", "-c", command], env=env).returncode, 0)
                    env["REPLY"] = "no"
                    self.assertNotEqual(subprocess.run(["/bin/sh", "-c", command], env=env).returncode, 0)


if __name__ == "__main__":
    unittest.main()
