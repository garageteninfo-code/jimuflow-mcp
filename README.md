# JimuFlow: connect scales, measuring tools, sensors and office devices to your AI (MCP)

**JimuFlow** is a web app that lets your own AI use the devices you already have. It runs in Google Chrome on your PC. There is nothing to install.

Before writing to or operating a device, JimuFlow returns the details to your AI, and the AI asks a person. It runs only after the person approves. Reading values needs no confirmation (you can turn it on in the app).

- Website: https://harvest-office.com
- 日本語: [README.ja.md](README.ja.md)

> This repository contains documentation and the connection programs used on your computer (the pc folder). The JimuFlow app itself is closed source.

## What you can connect

| Product | Devices | Connection |
|---|---|---|
| JimuFlow Instruments & Sensors | Scales (Mettler Toledo MT-SICS), digital measuring tools, environmental sensors (Modbus RTU) | USB, RS-232 / RS-485 adapters, Bluetooth (BLE) |
| JimuFlow Office Devices | Multifunction printers and printers, incoming faxes, CSV ledgers, barcode readers | Print window and scan folder on your PC, fax-to-email, USB |

For other devices that connect by COM, USB or Bluetooth, your AI can create functions from the device manual, and a person checks and adds them. Devices that connect only over the LAN, such as Modbus TCP, are not supported.

## Test status (December 2026)

| Item | Status |
|---|---|
| Claude (custom connector) | Checked with the real service |
| Gemini | Connection and calling functions checked with the real service (cannot read the contents of scanned fax PDFs) |
| Bluetooth (BLE) | Checked with a smartphone acting as a BLE device |
| Scales, measuring tools, Modbus RTU sensors, USB HID / WebUSB | Checked with test devices. Not yet checked with commercial devices |
| Printing and scanning | Checked up to the Chrome print window and the scan folder. Not yet checked on a real printer |
| Fax | Checked with test emails. Not yet checked with a multifunction printer's fax forwarding |

## How to connect your AI

1. Open https://harvest-office.com in Chrome on your PC, choose a product, and start the free trial.
2. Choose the device type, then select "Connect".
3. Choose the AI you use and select "Add". Add it once as a remote MCP server (custom connector), and your AI can use all the devices you have connected.
4. On the permission page, check the devices to use and select "Allow".
5. In the AI chat, start your request with "Using JimuFlow, ...".

Depending on its settings, your AI may also ask before reading.

Connecting requires approval on the JimuFlow permission page. To let an AI use only one device, you can also use the address for that device. You can revoke an AI at any time on the "AI" tab in the app.

Server entry in the official MCP Registry: `com.harvest-office/jimuflow`

The address in the registry (https://relay.harvest-office.com/mcp) only provides product, price and setup information and device lookup. To use your devices, add JimuFlow to your AI with the steps above.

## Where your data goes

Device settings stay in your browser. Data between your devices and your AI passes through our relay, which forwards it and does not store it. Incoming emails such as faxes are held encrypted until your app receives them, for up to 7 days.

## Pricing

Free while the tester program is open. No payment method is needed. The program closes when 20 companies qualify, and JimuFlow stops automatically 7 days later; nothing is charged. The first 20 companies that help us test with a real device can use one device free of charge, for good.

| | Base (includes 1 device) | Each additional device |
|---|---|---|
| Monthly | USD 69 | USD 19 |
| Annual | USD 690 | USD 190 |

Prices exclude tax. In countries that don't use the US dollar, prices are converted into your local currency at the exchange rate on the day you subscribe. You use your own AI account.

## Contact

info@harvest-office.com (HARVEST OFFICE, Osaka, Japan)
