# JimuFlow — MCP connector for office devices (scales, MFPs, receipt printers, barcode readers)

**JimuFlow** is a Windows app that gives your AI (any MCP or A2A client, such as Claude Desktop) access to the office devices you already have:

- **Weighing scales** — Mettler Toledo, **MT-SICS** (LAN, or USB / RS-232 COM port)
- **Multifunction printers (MFP)** — scan via **eSCL (AirScan / Mopria)**, print via **IPP**, fax
- **Receipt / kitchen order printers** — **ESC/POS** (port 9100)
- **Barcode readers** — line-based serial over TCP, or USB / RS-232 COM port
- **Partner AI agents** — **A2A**, with per-partner permissions

JimuFlow asks each device what it can do (for example MT-SICS `I0`, eSCL `ScannerCapabilities`, IPP `operations-supported`) and opens only those functions to your AI as MCP tools.

**Human approval before any device acts.** At first, every function that makes a device do something (print, scan, zero, tare, …) sends a confirmation to a staff member by **email or LINE**. The device acts only after they reply "yes" (or `1`). Functions you trust can later be set to "always". Read-only functions (read weight, ask capabilities) run without approval.

> **This repository contains documentation and configuration examples only.** The JimuFlow app itself is closed-source. Download is coming soon at **https://harvest-office.com**.

日本語の説明は [README.ja.md](README.ja.md) にあります。

## Connect your AI client

JimuFlow works with any MCP client that can start a local program (stdio), for example Claude Desktop, Claude Code, Cursor, VS Code and Gemini CLI. Partner AIs connect through A2A. The steps below use Claude Desktop as an example.

1. Install JimuFlow on a Windows PC on the same office network as your devices, and finish the first setup in the browser screen it opens.
2. For Claude Desktop, open its config file: \%APPDATA%\Claude\claude_desktop_config.json`. For other clients, add the same command and args in that client's MCP settings.`
2. In your AI client's MCP settings, add a server named "jimuflow" with command `C:\Program Files\JimuFlow\jimuflow.exe` and args `--mcp`.
3. Example for Claude Desktop (`%APPDATA%\Claude\claude_desktop_config.json`): see [`examples/claude_desktop_config.json`](examples/claude_desktop_config.json).

4. Restart your AI client. The device functions JimuFlow found appear as tools.

`jimuflow.exe --mcp` is a small stdio bridge. It forwards MCP messages to the JimuFlow service running on the same PC (`127.0.0.1` only, with a local token). If JimuFlow is not running, your AI gets an error instead of a device action.

## Supported devices (as of December 2026)

| Device | Protocol | What the AI can do (if the device supports it) |
|---|---|---|
| Scale (Mettler Toledo) | MT-SICS | read stable / immediate weight, zero, tare, … (from `I0`) |
| MFP | eSCL, IPP | scan (flatbed / ADF, color, resolution, format), print PDF, fax |
| Receipt / order printer | ESC/POS | print tickets and labels; non-Latin scripts printed as images |
| Barcode reader | serial (TCP or COM) | read scanned codes |
| Partner AI | A2A | only the functions you allow for that partner |

Devices not on this list can be added as a paid custom connector.

## Where your data stays

Device traffic stays on your PC. Messages from outside (partner AIs, fax-to-email) are stored encrypted on the relay and deleted when your PC picks them up (or after 7 days).

## Pricing

30-day free trial, no card needed. Then monthly: base 69 USD + 69 USD per connected device (all printers together count as one). Japan: 9,800 JPY + 10,000 JPY per connected device (tax incl.). The app UI supports 35 languages.

## Contact

- Website: https://harvest-office.com
- Email: garageten.info@gmail.com
- Made by HARVEST OFFICE (Osaka, Japan)

Keywords: MCP server, Model Context Protocol, Claude Desktop, A2A, human-in-the-loop, Mettler Toledo, MT-SICS, weighing scale, eSCL, AirScan, Mopria, IPP, MFP, scanner, fax, ESC/POS, receipt printer, kitchen printer, barcode scanner, RS-232, COM port, Windows
