# LaMetric TIME Recovery Toolkit

Provision a LaMetric TIME from Linux when the mobile app cannot connect.

The useful path is Wi-Fi setup mode: the clock broadcasts a temporary AP, exposes a local
HTTP setup API, accepts the account binding and target Wi-Fi settings, then joins the
configured network.

USB showed up as a gadget/mass-storage device, and Bluetooth was discoverable, but neither
was needed for provisioning.

## How It Fits Together

Moving parts:

- Linux scripts: join the setup AP, call the setup API, and restore Wi-Fi afterward.
- LaMetric cloud: turns account login into an account API key and reports device IPs.
- Clock setup AP: `172.18.17.1`, accepts `/api/v1/setup/*` calls while in setup mode.
- Target LAN: where the clock appears after successful provisioning.
- Local device API: `http://DEVICE_IP:8080` or `https://DEVICE_IP:4343`.
- Android APK: source for hidden setup endpoints, payload fields, and status codes.

## Setup Flow

1. Login to `developer.lametric.com` or provide `LAMETRIC_ACCOUNT_API_KEY`.
2. Join the clock setup AP from the configured Wi-Fi interface.
3. `PUT /api/v1/setup/account`
4. `PUT /api/v1/setup/wifi`
5. Poll `GET /api/v1/setup/status` until status `2`, `3`, or an error code.
6. `PUT /api/v1/setup/confirm`
7. Query the cloud device list for the clock IP.
8. Use the local API at `http://DEVICE_IP:8080/api/v2/device` or HTTPS on `:4343`.

## Requirements

- Linux with NetworkManager
- `curl`, `jq`, `nmcli`, `rg`, `ip`, `python3`
- A working internet route while the Wi-Fi interface is temporarily connected to the clock AP

## Configure

Start from the example env file:

```sh
cd ~/src/lametric-time
cp .env.example .env
chmod 600 .env
$EDITOR .env
set -a
. ./.env
set +a
```

Minimum values:

```sh
LAMETRIC_SETUP_AP='LM1234'
LAMETRIC_WIFI_SSID='YOUR_WIFI_SSID'
LAMETRIC_WIFI_PASSWORD='YOUR_WIFI_PASSWORD'
LAMETRIC_ACCOUNT_EMAIL='you@example.com'
LAMETRIC_ACCOUNT_PASSWORD='YOUR_LAMETRIC_PASSWORD'
```

Use command hooks if values should come from another tool:

```sh
LAMETRIC_ACCOUNT_EMAIL_CMD='your-email-command'
LAMETRIC_ACCOUNT_PASSWORD_CMD='your-password-command'
LAMETRIC_WIFI_PASSWORD_CMD='your-wifi-password-command'
```

You can also bypass account login:

```sh
LAMETRIC_ACCOUNT_API_KEY='ACCOUNT_API_KEY'
LAMETRIC_ACCOUNT_API_KEY_CMD='your-account-api-key-command'
```

Common optional settings:

```sh
LAMETRIC_IFACE='wlan0'
LAMETRIC_RESTORE_WIFI_CONNECTION='Your Normal Wi-Fi'
LAMETRIC_TZ='Europe/Paris'
LAMETRIC_LOCALE='en_US'
```

## Provision

With `.env` loaded:

```sh
./scripts/provision.sh
```

Or inline:

```sh
LAMETRIC_ACCOUNT_EMAIL_CMD='your-email-command' \
LAMETRIC_ACCOUNT_PASSWORD_CMD='your-password-command' \
LAMETRIC_WIFI_PASSWORD_CMD='your-wifi-password-command' \
./scripts/provision.sh \
  --setup-ap LM1234 \
  --ssid YOUR_WIFI_SSID \
  --restore-wifi 'Your Normal Wi-Fi'
```

Useful flags:

```text
--setup-ap NAME       setup AP broadcast by the clock, for example LM1234
--ssid SSID           target Wi-Fi SSID
--restore-wifi NAME   NetworkManager connection to restore after setup
--iface IFACE         Wi-Fi interface to move onto the setup AP
--timezone TZ         time zone sent to the clock
--locale LOCALE       locale sent to the clock
--no-restore          leave Wi-Fi as-is after the script exits
```

## Useful Commands

Read setup status:

```sh
./scripts/setup-status.sh --connect --setup-ap LM1234
```

Scan Wi-Fi networks visible to the clock:

```sh
./scripts/wifi-list.sh --connect --setup-ap LM1234
```

Read local device info after registration:

```sh
./scripts/device-info.sh --serial DEVICE_SERIAL
```

If you already know the clock IP:

```sh
./scripts/device-info.sh --ip DEVICE_IP
```

If you already have the device API key:

```sh
LAMETRIC_DEVICE_API_KEY='DEVICE_API_KEY' ./scripts/device-info.sh --ip DEVICE_IP
```

## Auth And Endpoints

```text
Cloud login          email/password -> account API key
Setup API            Basic user:<account API key>
Cloud device list    Basic user:<account API key>
Local device API     Basic dev:<device API key>
```

Setup API base:

```text
http://172.18.17.1/api/v1
```

Provisioning endpoints:

```http
PUT  /setup/account
PUT  /setup/wifi
GET  /setup/status
PUT  /setup/confirm
```

Other useful setup endpoints:

```http
POST /setup/ping
PUT  /setup/cancel
GET  /wifi
GET  /wifi/list
```

The account endpoint is `/setup/account`, not `/setup/user`.

Local device API bases observed:

```text
http://DEVICE_IP:8080
https://DEVICE_IP:4343
```

## Status Codes

```text
0   not connecting
1   connecting
2   connected
3   registered
10  invalid Wi-Fi credentials
11  failed to obtain IP
12  unknown Wi-Fi error
20  no internet
30  server error
31  auth server error
32  SSL error
```

## APK Notes

The APK was useful because the public docs do not describe the setup AP API. Inspecting it
gave us the endpoint names, request payload fields, auth behavior, and status meanings used
by the mobile app.

APK inspected:

```text
LaMetric-Time-2.10.4-com.smartatoms.lametric.apk
SHA256: 0f11dd80c1c8fe0b1e97646530e58429d7feee1d12d8242320945604d8810679
Source: https://lametric-time.en.aptoide.com/app
```

Relevant classes:

```text
Lcom/smartatoms/lametric/client/LaMetric$i;                  setup client
Lcom/smartatoms/lametric/client/LaMetricWeb$Device;          cloud device client
Lcom/smartatoms/lametric/client/c;                           Basic auth helper
Lcom/smartatoms/lametric/model/device/DeviceInfoWifi;        Wi-Fi payload model
Lcom/smartatoms/lametric/model/device/DeviceAccount;         setup account payload model
Lcom/smartatoms/lametric/model/device/SetupStatus;           setup status model
```

Useful findings:

- setup account endpoint: `/api/v1/setup/account`
- setup Wi-Fi endpoint: `/api/v1/setup/wifi`
- setup status endpoint: `/api/v1/setup/status`
- setup confirm endpoint: `/api/v1/setup/confirm`
- setup auth: `user:<account API key>`
- local API auth: `dev:<device API key>`
- Wi-Fi payload fields: `mode`, `essid`, `hidden`, `encryption`, `password`
- account payload fields: `api_key`, `time`, `locale`, `time_zone_id`, `time_zone_offset`
- status code meanings listed above
- correction: `/setup/account`, not `/setup/user`

Inspect DEX:

```sh
python3 tools/dex_scan.py extracted/classes3.dex --pattern 'setup|wifi|api/v1'
python3 tools/dex_fields.py extracted/classes3.dex 'Lcom/smartatoms/lametric/model/device/SetupStatus;'
python3 tools/dex_dump_method.py extracted/classes3.dex 'Lcom/smartatoms/lametric/client/LaMetric$i;' '*'
```

## References

- https://lametric-documentation.readthedocs.io/en/latest/reference-docs/device-authorization.html
- https://help.lametric.com/support/solutions/articles/6000005944-configuration
- https://lametric-time.en.aptoide.com/app
