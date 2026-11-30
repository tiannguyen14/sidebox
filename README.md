# Sidebox

App Mac nhẹ để dùng nhiều tài khoản web (Gmail, Calendar, Messenger, Instagram, Threads…) trong một cửa sổ. Viết bằng Swift + WebKit, không dùng Electron.

## Cài đặt
Tải `Sidebox-x.y.dmg` ở mục [Releases](https://github.com/tiannguyen14/sidebox/releases), mở ra rồi kéo **Sidebox** vào **Applications**.
Lần đầu mở: chuột phải vào app → **Open** (app chưa được Apple ký).

Từ bản 1.1, app tự kiểm tra bản mới (menu **Sidebox → Kiểm tra cập nhật…**).

## Build
```bash
./build.sh install   # build + cài vào /Applications
./build.sh dmg       # đóng gói DMG
./release.sh 1.2 "Ghi chú"   # phát hành lên GitHub + cài máy này
```
