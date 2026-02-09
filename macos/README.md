# SonFB macOS API

Mục tiêu: gọi `sonfbctl` trên iPhone từ macOS bằng SSH và nhận JSON.

> Lưu ý: SonFB hiện có **web UI chạy trực tiếp trên iPhone** tại `http://IP_IPHONE:9493`.
> Phần macOS này là tuỳ chọn, dùng khi bạn muốn gọi qua SSH hoặc cần server riêng trên Mac.

## 1) Build nhanh (Swift script)

```bash
cd macos
swiftc SonFBAPI.swift sonfbctl-mac.swift -o sonfbctl-mac
```

## 2) Ví dụ gọi

```bash
./sonfbctl-mac --host 192.168.1.176 list
./sonfbctl-mac --host 192.168.1.176 backup
./sonfbctl-mac --host 192.168.1.176 backup my_account_1
./sonfbctl-mac --host 192.168.1.176 wipeall
./sonfbctl-mac --host 192.168.1.176 restore 20260205-154038
```

Nếu dùng key riêng:

```bash
./sonfbctl-mac --host 192.168.1.176 --identity ~/.ssh/id_rsa backup
```

## 3) API JSON trả về

Tất cả lệnh trả JSON.

- **list**

```json
{ "ok": true, "backups": [ {"name": "20260205-154038", "created_at": "..."} ] }
```

- **backup**

```json
{ "ok": true, "backup": "20260205-154038" }
```

- **restore**

```json
{ "ok": true, "keychain_added": 7, "keychain_failed": 0, "keychain_db": "restored" }
```

- **wipe**

```json
{ "ok": true }
```

- **wipeall**

```json
{ "ok": true, "keychain_deleted": 7 }
```

- **paths**

```json
{ "ok": true, "paths": { "data": "...", "groups": [...] } }
```

## 4) Gợi ý tích hợp macOS app

Dùng `SonFBAPI` (Swift) để gọi SSH và parse JSON:

```swift
let api = SonFBAPI(host: "192.168.1.176")
let json = try api.backup()
let obj = parseJSON(json)
```

## 5) Lưu ý

- iPhone cần SSH, key đã setup.
- `sonfbctl` nằm ở `/usr/local/bin/sonfbctl`.
- JSON stdout là nguồn dữ liệu chính để UI hiển thị.

---

# SonFB Web Control (macOS)

Bạn có thể chạy 1 web server trên macOS để mở UI điều khiển (giống AutoTouch) theo IP:PORT.

## Build server

```bash
cd macos
swiftc SonFBAPI.swift sonfb-server.swift -o sonfb-server
```

## Chạy server

```bash
./sonfb-server --phone 192.168.1.176 --port 9493
```

Sau đó mở trình duyệt:

```
http://<IP_MAC>:9493
```

UI có sẵn:
- Backup (có tên hoặc không)
- Wipe / Wipeall
- Restore
- List / Paths

## Lưu ý port

Port hợp lệ trong khoảng 1–65535. Mặc định là 9493.

## Auto-start giống AutoTouch

Bạn có thể chạy server tự động bằng LaunchAgent (không cần gõ lệnh mỗi lần).

Ví dụ chạy với environment variables:

```bash
export SONFB_PHONE=192.168.1.176
export SONFB_PORT=9493
./sonfb-server
```

Mặc định server sẽ đọc các biến:
`SONFB_PHONE`, `SONFB_USER`, `SONFB_SSH_PORT`, `SONFB_IDENTITY`, `SONFB_BIND`, `SONFB_PORT`.
