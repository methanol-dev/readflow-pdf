<div align="center">

# ReadFlow — Đọc PDF Thông Minh (Reflow) & Sách Nói Tiếng Việt (TTS Audiobook)

**Ứng dụng đọc sách PDF dàn trang thông minh (PDF Reflow / Liquid Mode) và nghe sách nói PDF liên tục (Text-to-Speech Audiobook) cho Android & iOS, tối ưu riêng cho tiếng Việt.**

[![Latest Release](https://img.shields.io/github/v/release/methanol-dev/readflow-pdf?label=Release&color=2563eb)](https://github.com/methanol-dev/readflow-pdf/releases/latest)
[![Build CI](https://github.com/methanol-dev/readflow-pdf/actions/workflows/build.yml/badge.svg)](https://github.com/methanol-dev/readflow-pdf/actions/workflows/build.yml)
[![Downloads](https://img.shields.io/github/downloads/methanol-dev/readflow-pdf/total?label=Downloads&color=16a34a)](https://github.com/methanol-dev/readflow-pdf/releases)
[![Platforms](https://img.shields.io/badge/Platform-Android%20%7C%20iOS-0f172a)](#-tải-về--cài-đặt-v301)
[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)](https://flutter.dev)

[Tải bản mới nhất (v3.0.1)](https://github.com/methanol-dev/readflow-pdf/releases/latest) · [Tính năng](#-tính-năng-nổi-bật) · [Có gì mới ở v3.0.1](#-có-gì-mới-ở-v301) · [Cài đặt Android & iOS](#-tải-về--cài-đặt-v301) · [Câu hỏi thường gặp](#-câu-hỏi-thường-gặp-faq)

</div>

---

## Vì sao chọn ReadFlow?

Đọc file PDF chữ nhỏ trên điện thoại thường phải phóng to và kéo ngang liên tục. **ReadFlow** tách văn bản thông minh từ PDF, xử lý sạch lỗi font/dấu tiếng Việt và dàn lại chữ vừa khít màn hình như sách EPUB (**PDF Reflow / Liquid Mode**), đồng thời biến mọi tài liệu PDF thành **sách nói tiếng Việt offline (TTS Audiobook)** chạy mượt cả trên **Android** lẫn **iPhone/iPad**.

---

## 🌟 Tính Năng Nổi Bật

### 1. 📖 Đọc PDF Dàn Trang Thông Minh (Smart PDF Reflow)
- **Tối ưu PDF tiếng Việt**: Bộ tách chữ hai tầng (Syncfusion + Pure-Dart Safe Extractor) xử lý triệt để lỗi tách dấu, nhảy font, CMap 2-byte, `/ActualText` UTF-16BE và nối từ gạch nối có dấu cuối dòng.
- **Vừa khít mọi màn hình**: Tự động ngắt đoạn thông minh, hỗ trợ cả **Lật từng trang** (vuốt ngang / chạm viền) và **Cuộn dọc liên tục**.
- **Chuyển đổi tức thì sang Trang gốc PDF**: Xem nguyên bản bố cục, bảng biểu, hình ảnh bằng chế độ **Original PDF (Pinch-to-Zoom)**.

### 2. 🎧 Nghe Sách Nói PDF Tiếng Việt (Continuous TTS Audiobook)
- **Đọc liên tục toàn bộ sách**: Tự động đọc từng đoạn, tự sang trang mới, tự bỏ qua trang trắng khi tiến hoặc lùi, và chạy mượt trên nền (hỗ trợ `AVAudioSession` cho iOS và Audio Focus cho Android).
- **Mini-Player tiện lợi**: Tạm dừng / tiếp tục, chuyển đoạn trước–sau, tùy chỉnh tốc độ `0.5x` – `2.0x` đã hiệu chuẩn cho từng nền tảng.
- **Tô sáng & cuộn theo giọng đọc**: Tự động highlight đoạn đang phát với độ tương phản đạt chuẩn WCAG trên cả nền sáng lẫn nền tối, tự cuộn tới đúng đoạn đang đọc.
- **Giọng đọc bản địa offline**: Tận dụng Google Speech Services (Android) và Apple AVSpeechSynthesizer (iOS) với ưu tiên `vi-VN` / `vi`.

### 3. 🎨 Giao Diện Bảo Vệ Mắt & Tùy Biến Sâu
- **5 bảng màu bảo vệ mắt**: Giấy vàng Sepia, Trắng tinh khôi, Đêm tối dịu mắt, Đen tuyền AMOLED, Xanh lá thư giãn — kèm bộ chọn màu nền/chữ tùy ý có kiểm tra tương phản.
- **Tùy chỉnh kiểu chữ**: Cỡ chữ (`12 – 34 pt`), giãn dòng (`1.2x – 2.6x`), lề ngang, font chữ (Mặc định, Serif, Sans, Mono) và căn đều hai bên (Justify).

### 4. 📑 Mục Lục Đa Cấp, Bookmark & Riêng Tư Tuyệt Đối
- **Mục lục PDF (TOC) đầy đủ**: Hỗ trợ mục lục lồng nhau nhiều cấp và liên kết đích đặt tên (Word, LaTeX, LibreOffice, InDesign).
- **Đánh dấu trang (Bookmark)** không giới hạn, cập nhật tức thì trong hộp thoại mục lục.
- **100% Offline & An toàn**: File PDF và dữ liệu tiến độ đọc lưu cục bộ trên máy, không tải lên máy chủ ngoài, không thu thập dữ liệu người dùng.

---

## 🆕 Có Gì Mới Ở v3.0.1

- **Sửa lỗi ổn định PDF gốc**: Khắc phục crash khi thoát màn hình trong lúc mở PDF gốc và chống rò rỉ bộ nhớ/file descriptor của `pdfx`.
- **An toàn tủ sách iOS khi re-sign / cập nhật**: Lưu đường dẫn tương đối (`books/<filename>`) trong SQLite v4 kèm tự động migrate dữ liệu cũ, không còn mất sách sau mỗi lần gia hạn 7 ngày trên AltStore / Sideloadly.
- **Chặn lỗi cache trang trắng & PDF có mật khẩu**: Phát hiện rõ PDF được bảo vệ bằng mật khẩu (`/Encrypt`), không ghi đè trang lỗi vào `page_cache` và TTS tự dừng an toàn khi gặp trang lỗi.
- **Nâng cấp TTS Audiobook**: Chống đọc chồng/âm thanh nền ma khi thoát màn hình, tự cắt đoạn dài >4000 ký tự trên Android, hỗ trợ audio nền `AVAudioSession` trên iOS và Android Audio Focus.
- **Cải thiện tách chữ tiếng Việt & UI**: Sửa lỗi nối từ gạch nối có dấu (`\p{L}`), CMap 2-byte, Form XObject, mục lục đa cấp, độ tương phản highlight TTS và chống nhảy vị trí khi đổi chế độ xem.

---

## 📲 Tải Về & Cài Đặt (v3.0.1)

Tải trực tiếp bản phát hành mới nhất tại [**GitHub Releases (Latest)**](https://github.com/methanol-dev/readflow-pdf/releases/latest):

| Nền tảng | Tệp cài đặt | Cách cài đặt |
|---|---|---|
| **Android** (7.0+ / API 24+) | `ReadFlow-v3.0.1-Android.apk` | Tải file `.apk` và mở trực tiếp để cài đặt |
| **iOS** (iOS 15.0+) | `ReadFlow-v3.0.1-iOS.ipa` | Cài qua [Sideloadly](https://sideloadly.io/) hoặc [AltStore](https://altstore.io/) |

### Hướng dẫn cài trên iPhone / iPad (Sideload)
1. Tải `ReadFlow-v3.0.1-iOS.ipa` từ mục [Releases](https://github.com/methanol-dev/readflow-pdf/releases/latest).
2. Cắm iPhone vào máy tính, mở **Sideloadly** (hoặc **AltStore**), kéo file `.ipa` vào và đăng nhập Apple ID.
3. Nhấn **Start** để cài lên máy, sau đó vào **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** để tin cậy chứng chỉ nhà phát triển.

---

## 🛠️ Công Nghệ & Build Từ Mã Nguồn

- **Framework**: Flutter `3.50+` (Dart `3.14+`)
- **PDF Engine**: [`syncfusion_flutter_pdf`](https://pub.dev/packages/syncfusion_flutter_pdf) + Pure-Dart Safe Extractor + [`pdfx`](https://pub.dev/packages/pdfx)
- **TTS Engine**: [`flutter_tts`](https://pub.dev/packages/flutter_tts)
- **Storage**: SQLite ([`sqflite`](https://pub.dev/packages/sqflite)) & [`shared_preferences`](https://pub.dev/packages/shared_preferences)
- **CI/CD**: GitHub Actions tự động kiểm tra `flutter analyze`, chạy unit/widget tests và đóng gói `.apk` / `.ipa`.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### Ký Release APK cố định (Android Signing)
Để nâng cấp bản mới mà không mất dữ liệu tủ sách/bookmark trên Android:
- **Build cục bộ**: Tạo file `android/key.properties` (đã có trong `.gitignore`) với các trường `storeFile`, `storePassword`, `keyAlias`, `keyPassword`.
- **Build trên GitHub Actions**: Thêm 4 Repository Secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.

---

## ❓ Câu Hỏi Thường Gặp (FAQ)

- **ReadFlow có đọc được PDF tiếng Việt bị lỗi font hoặc tách dấu không?**
  Có. ReadFlow sử dụng bộ tách chữ hai tầng kết hợp chuẩn hóa layout và CMap 2-byte dành riêng cho tài liệu PDF tiếng Việt.
- **Có thể nghe sách nói PDF khi tắt màn hình không?**
  Có. ReadFlow hỗ trợ phát âm thanh nền trên cả Android và iOS (đã cấu hình `UIBackgroundModes: audio` và `AVAudioSession`).
- **Trên iOS gia hạn Sideloadly / AltStore sau 7 ngày có bị mất sách không?**
  Từ bản `v3.0.1`, ReadFlow lưu đường dẫn tương đối trong cơ sở dữ liệu nên tủ sách, trang đang đọc và bookmark vẫn hoạt động bình thường sau khi cập nhật hoặc re-sign.

---

## ⚖️ Ghi Chú Bản Quyền & Giấy Phép

- Dự án sử dụng thư viện [`syncfusion_flutter_pdf`](https://pub.dev/packages/syncfusion_flutter_pdf), chịu sự điều chỉnh của **Syncfusion Essential Studio License** (yêu cầu **Syncfusion Community License** miễn phí cho cá nhân/tổ chức đủ điều kiện có doanh thu < 1 triệu USD/năm và < 5 lập trình viên, hoặc **Syncfusion Commercial License**).
- Do phụ thuộc vào thành phần thương mại/Community của Syncfusion, ReadFlow **không** phát hành theo giấy phép mã nguồn mở OSI khi vẫn tích hợp `syncfusion_flutter_pdf`. Người dùng và bên phân phối lại cần tuân thủ điều khoản cấp phép tương ứng của Syncfusion.
