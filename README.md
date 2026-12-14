# Cloudflare DDNS Updater

A small, dependency-free DDNS client for Cloudflare: it discovers the
host's current public IPv4 address (with several fallback sources),
compares it with the A record Cloudflare already has, and PATCHes the
record **only when the address actually changed**. Ships with systemd
service + timer units that run it every 5 minutes.

## 中文简介

Cloudflare DDNS 动态 IP 更新器：多源查询公网 IP，与 Cloudflare 现有
A 记录比对，变了才 PATCH 更新，没变就安静退出。附 systemd 定时器
示例，每 5 分钟跑一次。令牌只从环境变量读，仓库里没有任何真实
域名、ID 或令牌。

## Token discipline (read this first)

- Create a **scoped API token**: Cloudflare dashboard → My Profile →
  API Tokens → Create Token → permission **Zone / DNS / Edit**, zone
  resources limited to the **single zone** this record lives in.
- **Never use the Global API Key.** It can do everything to every zone
  in the account; a leaked DDNS script would hand over your whole DNS.
  A single-zone DNS-Edit token can only rewrite records in that one
  zone — bad, but bounded.
- Store the token in an environment file owned by root, mode `600`
  (the systemd unit reads `/etc/cloudflare-ddns.env`). It never goes
  in the script, in git, or in a command line other users can see in
  the process list.

## Features

- Multi-source public-IP discovery (four echo services, first valid
  IPv4 wins) so one dead endpoint cannot stall updates.
- Change-only updates: no API write, no log noise, when the address
  is unchanged — safe to run every few minutes forever.
- `--dry-run` prints what would change without sending anything.
- No `jq` dependency; the two fields it needs are parsed directly.
- TTL and proxied flag are configurable; defaults (TTL 120, DNS-only)
  suit records you connect to directly.
- systemd `oneshot` service + timer (boot delay 2 min, then every
  5 min), so it survives reboots and address changes alike.

## Install / Usage

1. Create the A record once in the Cloudflare dashboard (any placeholder
   IP), and note the Zone ID and the record's ID (the record ID is
   visible via the API: `GET /zones/{zone_id}/dns_records?name=...`).
2. Create the scoped token as described above.
3. Try it by hand first:

   ```bash
   CF_API_TOKEN='<token>' \
   CF_ZONE_ID='<zone-id>' \
   CF_RECORD_ID='<record-id>' \
   CF_RECORD_NAME='home.example.com' \
   bash ddns.sh --dry-run
   ```

4. Install for real:

   ```bash
   sudo install -m 0755 ddns.sh /usr/local/bin/ddns.sh
   sudo install -m 0644 systemd/cloudflare-ddns.service /etc/systemd/system/
   sudo install -m 0644 systemd/cloudflare-ddns.timer /etc/systemd/system/
   sudoedit /etc/cloudflare-ddns.env   # the four CF_* variables
   sudo chmod 600 /etc/cloudflare-ddns.env
   sudo systemctl daemon-reload
   sudo systemctl enable --now cloudflare-ddns.timer
   systemctl list-timers cloudflare-ddns.timer
   journalctl -u cloudflare-ddns.service -n 20
   ```

## Repository structure

```
.
├── ddns.sh                            # the updater (bash + curl only)
├── systemd/
│   ├── cloudflare-ddns.service        # oneshot unit, env-file driven
│   └── cloudflare-ddns.timer          # every 5 minutes
├── LICENSE
└── .gitignore                         # env files stay out of git
```

## Notes and pitfalls

- **Proxied vs DNS-only** — if you connect to the record directly (SSH,
  VPN, NAS, game server), keep `CF_PROXIED=false`; Cloudflare's proxy
  only forwards HTTP(S) on standard ports and will break everything else.
- **CGNAT** — if your ISP puts you behind carrier-grade NAT, the public
  IP you discover is shared and inbound connections will not reach you
  no matter what DNS says. DDNS cannot fix CGNAT; use a tunnel instead.
- **TTL** — 120 s means clients see a new address within about two
  minutes of an update. Lower is not better; it just adds query load.
- **IPv6** — this script maintains an A record only. For AAAA, run a
  sibling script rather than bolting both into one; failure modes differ.

## Roadmap

- Optional AAAA (IPv6) mode with the same change-only discipline.
- Multiple records from one env file.
- `--check` mode for monitoring (exit non-zero when record != reality).

## Contributing

Issues and pull requests are welcome. Keep the posture: scoped tokens
only, no Global API Key support, no real domains/IDs/tokens in examples.

## License

MIT — see [LICENSE](LICENSE).
