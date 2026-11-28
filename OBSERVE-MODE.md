# Observe Mode - Response Capturing

## Co je nového

V observe módu nyní zachytává **obousměrnou komunikaci**:

### Request Flow (auto → Tesla server)
- Loguje se jako `OBSERVE_REQUEST` do `logs/hits.jsonl`
- Request body se ukládá do `logs/requests/YYYYMMDD-HHMMSS-{md5}.bin`

### Response Flow (Tesla server → auto)
- Loguje se jako `OBSERVE_RESPONSE` do `logs/hits.jsonl`
- Response body se ukládá do `logs/responses/YYYYMMDD-HHMMSS-{md5}.bin`
- Automaticky parsuje JSON odpovědi pro náhled

## Log Structure

```json
{
  "ts": "2026-11-28T23:45:12+0100",
  "name": "OBSERVE_RESPONSE",
  "method": "POST",
  "url": "https://api-prd.vn.cloud.tesla.cn/api/1/features/config",
  "req_bytes": 234,
  "req_md5": "abc123...",
  "req_file": "20261128-234512-abc123.bin",
  "vin": "5YJ3E1EA...",
  "resp_status": 200,
  "resp_bytes": 282,
  "resp_md5": "def456...",
  "resp_file": "20261128-234512-def456.bin",
  "resp_json": {"full_self_driving": true, ...},
  "resp_head": "{\"full_self_driving\":true,..."
}
```

## Directory Structure

```
logs/
├── hits.jsonl              # Všechny události
├── requests/               # Request bodies
│   └── 20261128-234512-abc123.bin
├── responses/              # Response bodies (NOVÉ!)
│   └── 20261128-234512-def456.bin
└── handshake.log          # TLS handshakes
```

## Benefits

✅ Vidíš skutečný payload od Tesly
✅ Porovnáš co auto poslalo vs. co dostalo zpět
✅ Analyzuješ features které Tesla skutečně posílá
✅ Request a response jsou spárované v jednom logu
✅ Dashboard může zobrazit diff mezi request/response

## Usage

Stačí nastavit observe mód - funguje automaticky:

```bash
echo '{"mode":"observe"}' > app/mode.json
# nebo přes dashboard
```

Pak sleduj logy:
```bash
tail -f logs/hits.jsonl | grep OBSERVE_RESPONSE
ls -lh logs/responses/
```
