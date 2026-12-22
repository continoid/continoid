"""The relay health checks must use the STUN client's supported options and require a reply."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]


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
