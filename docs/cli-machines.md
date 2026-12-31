# Mac command-line transfers

Use `continoid` to send or fetch files and folders between trusted Macs. The command runs independently of the Mac app and pairs using its own identity.

Install from source on each Mac with stable Rust and the Xcode Command Line Tools. Run this from the repository root.

```sh
cargo install --locked --path rust/cli
continoid --help
```

## Trust two Macs

Set up Tailscale on both Macs. Run `continoid setup --name laptop` on the first and `continoid setup --name buildbox` on the second. Set up the per-user LaunchAgent while signed in to the Mac's graphical session. Setup asks whether Macs on the same Tailscale account may request trust. If you enable that option, approve the other Mac from both terminals.

```sh
# On laptop
continoid trust buildbox

# On buildbox
continoid trust laptop
```

To confirm a pairing code instead, run `continoid pair --allow` on one Mac and `continoid pair --to buildbox` on the other. Use the receiving Mac’s Tailscale name or address. Compare and confirm the code at both ends, then use `continoid trust` on each Mac. `continoid machines` lists the names and IDs you can use.

Each Mac sets its own permissions. Use `--read-only` to allow the peer to list and fetch files or `--write-only` to allow it to send files. The home folder is available subject to the CLI’s protected-path rules. Use `continoid allow /full/path` to grant a folder outside the home directory, and `continoid allow --remove /full/path` to withdraw that grant.

## Send and fetch

```sh
continoid send ./report.pdf buildbox:incoming/
continoid ls buildbox:incoming/
continoid get buildbox:incoming/report.pdf ./downloads/
```

Remote paths are relative to the other Mac’s home folder unless you use an absolute path. `send` and `get` also accept folders. For scripts, use `--json` or `--silent`. Use `continoid transfers` to see recent transfers.

An optional [Continoid rendezvous server](connect-anywhere-deploy.md) can provide pairing links and connect Macs across networks. Configure its WebSocket URL with `continoid config set control_url wss://your-server.example`.
