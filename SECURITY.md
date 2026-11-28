# Security, privacy and what JAMBOREE changes

JAMBOREE is a portable installer for security-testing tools. It has not been independently audited. Parts of
it weaken security on purpose: it trusts an interception proxy's certificate, roots an emulator and redirects
its traffic. Use it on a test machine, or a Windows account you only use for testing.

## What stays inside the JAMBOREE folder

Almost everything. The tools JAMBOREE downloads (Java, Python, Node.js, Git, the Android SDK, emulator and
AVD, Burp, ZAP, Frida and the rest) live in the folder that holds `JAMBOREE.ps1`. Tools started from JAMBOREE
also get `HOME`, `USERPROFILE`, `APPDATA`, `LOCALAPPDATA` and `TEMP` pointed into that folder. Deleting the
folder removes them.

## What JAMBOREE changes outside its folder

| Change | Made by | How to undo it |
|---|---|---|
| Windows trusts Burp's CA certificate ("PortSwigger CA") for your user | Starting Burp (`PullCert`) | **Remove Burp CA from Windows** button |
| Burp preferences under `HKCU\SOFTWARE\JavaSoft\Prefs\burp` (EULA accepted, feedback off) | Burp buttons (`CheckBurp`, `CheckBurpPro`) | Delete that registry key |
| `OLLAMA_MODELS`, `OLLAMA_HOST`, `OLLAMA_KEEP_ALIVE`, `OLLAMA_FLASH_ATTENTION` user environment variables | **Ollama Windows EXE** | System Properties > Environment Variables |
| Older JAMBOREE versions set those variables machine-wide, with `OLLAMA_HOST=0.0.0.0` | Older **Ollama Windows EXE** | Same place, as administrator. **JAMBOREE Doctor** flags it |
| Ollama's Startup shortcut is removed | **Ollama Windows EXE** | Re-add it from the Ollama app |
| `.lmstudio-home-pointer` in your real user profile | **LM Studio** | Delete the file |
| `yt-dlp.exe` copied to `%LOCALAPPDATA%\Microsoft\WindowsApps` | **Ytdlp** | Delete the file |
| **All** `netsh interface portproxy` rules on the PC are deleted, after a backup is saved | **Clear netsh portproxy rules** | `netsh -f <the portproxy-backup file>` |
| WSL virtual disks are compacted (needs admin) | **WSL Shrink** | Nothing to undo |
| Digistump USB drivers installed (needs admin) | **Arduino IDE** | Device Manager or Apps |
| JAMBOREE restarts itself as administrator, after asking | Buttons that call `CheckAdmin` | Nothing to undo |

## What JAMBOREE does to the Android emulator

- **RootAVD/Install Magisk** roots it with Magisk.
- **Start Frida-Server** copies `frida-server` to `/data/local/tmp`, makes it world-writable and runs it as root.
- **Upload BURP.pem as System Cert** installs Burp's CA and the AlwaysTrustUserCerts Magisk module.
- **Force Traffic to BURP** adds iptables NAT rules that send the emulator's ports 80 and 443 to your PC's
  network address on port 8080. A reboot of the AVD clears them.
- **Install Base APKs** installs third-party APKs. Some come from GitHub releases (verified against GitHub's
  SHA-256), and some come straight from their websites (not verified).

**AVD -wipe-data** resets the emulator.

## Network exposure

- The Ollama and LM Studio servers that JAMBOREE starts listen on `127.0.0.1` (this PC only). Their APIs
  have no authentication. To reach them from other machines on purpose, set `JAMBOREE_BIND_HOST=0.0.0.0`
  before starting JAMBOREE.
- Burp's proxy listens on `127.0.0.1:8080` and ZAP's on `localhost:8081` by default.
- **Force Traffic to BURP** sends emulator traffic to your PC's network address, so Burp has to listen on all
  interfaces for it to work. That also lets other machines on your network use your Burp proxy. Block port
  8080 in Windows Firewall for other devices if that matters on your network.
- **JAMBOREE Doctor** lists the known JAMBOREE ports (Ollama, LM Studio, Burp, ZAP, Neo4j, PostgreSQL, RMS,
  SillyTavern) that are listening on all interfaces.

## Downloads and updates

- Downloads come from each tool's own site or GitHub releases, never from a JAMBOREE mirror. When the publisher
  gives a SHA-256 (GitHub release digests, OpenJDK's `.sha256` files), the file must match it or it is
  deleted. Other downloads are only checked for complete size. The log says which applies to each download.
- **Update JAMBOREE** downloads the script from GitHub, or from `JAMBOREE_UPDATE_URL`. It replaces your copy
  only if the download is a complete JAMBOREE script that parses. It keeps your current copy as
  `JAMBOREE.ps1.previous`, logs the SHA-256 of what it installed, and lists any hosts the new version contacts
  that the old one did not.
- An update from a mirror is not trusted just because it parses. Set `JAMBOREE_UPDATE_SHA256` to the SHA-256 you
  expect and the update is refused if it differs. Without it, the GUI asks you to confirm the URL, version and
  SHA-256, and a headless update (`-Headless 1`) is refused. Updaters are a favourite target: the 2025 Notepad++
  compromise reached users through its update channel.
- **Release cooldown.** `pip` and `npm` installs skip releases newer than 3 days (`--uploaded-prior-to` and
  `--before`), because a compromised package is usually found and pulled within days. Set
  `JAMBOREE_MIN_RELEASE_AGE_DAYS` to change the number of days, or to `0` to turn it off. Exact pins such as
  `frida==17.9.10` are not delayed. A cooldown is not proof of safety: it only avoids being first.
- On every start, JAMBOREE fetches the latest script from the same address to compare version numbers
  (3-second timeout).

## Threat model

Keep at least these risks in mind:

1. **Burp CA trust.** Anyone who has your Burp installation's CA private key can intercept your HTTPS traffic
   while Windows trusts that CA. Remove it when you finish testing.
2. **A rooted emulator** runs a world-writable frida-server as root. Apps you test on it, malicious ones
   included, run next to it.
3. **Services reachable from your network:** Burp set to all interfaces, or `JAMBOREE_BIND_HOST`.
4. **Downloads without a published checksum,** or a compromised upstream project.
5. **Target apps and test APKs** may themselves be malicious.
6. **Sharing your JAMBOREE folder or logs.** The folder can hold Burp projects and captured traffic, tool
   settings, chat histories and API keys. Paths in logs include your Windows user name. Share
   **JAMBOREE Doctor** output, not the folder.

## Reporting a security problem

Don't post exploit details, captured traffic or secrets in a public issue. Contact the maintainer privately
first, through https://rmccurdy.com (as listed in the README). For ordinary bugs, open an issue and include the
JAMBOREE Doctor output (see [CONTRIBUTING.md](CONTRIBUTING.md)).
