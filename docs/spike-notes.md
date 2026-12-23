# Giai đoạn 0: ghi chú spike

Ngày: 2026-12-23 · Máy: macOS 27.0 (arm64), Go 1.27.5 (Homebrew), Swift 6.4 (Command Line Tools, chưa cài Xcode)

## Đã kiểm chứng

| Hạng mục | Kết quả |
|---|---|
| Build `amcore` (CLI của amcore-hiro-go) trên macOS 27 arm64 | OK, binary 17 MB, không cần CGo |
| Build `amusic-dl` universal2 (arm64 + x86_64) bằng `lipo` | OK (`make universal`) |
| Metadata catalog không cần đăng nhập | OK: song, album, playlist đều resolve được qua `ampapi.Client` với storefront lấy từ link |
| Bài lẻ có số track/album đúng | OK: lấy song rồi ghép với bản ghi trong album (`Fragile`, bài số 4) |
| Playlist | OK: "Today's Hits" (us) trả về 50 bài; thông tin album được bổ sung theo lô bằng `AlbumsBatch` |
| Link radio/artist | Bị từ chối với mã `unsupported`, exit 2 |
| Chưa đăng nhập mà chạy `download` | Exit 3, event `{"type":"error","code":"not_signed_in"}` |
| Ghi tag M4A (title, track, artwork, lyrics, ISRC…) | OK trên file AAC tạo bằng `afconvert`, đọc lại bằng `mp4.ReadTags` |

## Chưa kiểm chứng (cần tài khoản Apple Music)

Các bước dưới đây cần Apple ID thật có gói Apple Music, và anh tự chạy vì có nhập mật khẩu và mã 2FA:

```sh
cd helpers/amusic-dl && make build
./bin/amusic-dl login --username you@example.com   # gõ mật khẩu + Enter, rồi mã 2FA + Enter
./bin/amusic-dl account --check
./bin/amusic-dl download "https://music.apple.com/vn/album/fragile/1600822017?i=1600822435" --quality aac  --artwork --lyrics --out-root ~/Music/amusic-test
./bin/amusic-dl download "https://music.apple.com/vn/album/fragile/1600822017?i=1600822435" --quality alac --artwork --lyrics --out-root ~/Music/amusic-test --overwrite
./bin/amusic-dl download "https://music.apple.com/vn/album/fragile/1600822017" --quality auto --artwork --lyrics --m3u8 --out-root ~/Music/amusic-test
```

Lưu ý: khi gõ mật khẩu ở terminal, ký tự vẫn hiện ra màn hình. App sẽ truyền mật khẩu qua stdin nên không gặp vấn đề này.

Những điểm cần xem khi chạy:
- `track_done` có `quality`/`codec`/`sample_rate`/`bit_depth` đúng với mức đã chọn không.
- File mở được trong Music.app/QuickTime, tag và ảnh bìa hiển thị đúng.
- Lyrics: bài có lyrics đồng bộ thì có file `.lrc`.
- Hi-Res: tìm một album có badge Hi-Res Lossless để kiểm tra `--quality hires` cho ra 24-bit/96 kHz trở lên.

## Phát hiện ảnh hưởng tới plan

1. **SDK v1.9.0 (bản release mới nhất) chưa có tính năng tải music video.** `download.NativeMusicVideo` chỉ có trên nhánh `main`. `amusic-dl` hiện từ chối link music video với mã `unsupported`. Khi SDK ra release mới thì thêm lại (khoảng nửa ngày).
2. **Không có AC3.** Nút "AC3" trong UI sẽ thành "E-AC-3" (`--quality ec3`). "Atmos" cũng đi qua `ec3` (Dolby Atmos dạng E-AC-3 JOC). Chưa kiểm tra file ec3 ghi ra `.m4a` có phát được trong QuickTime không.
3. **SDK không tự ghi tag.** File tải về chỉ có âm thanh, nên `amusic-dl` tự ghi tag bằng `mp4.WriteTags` của SDK. Không cần thêm thư viện ngoài.
4. **SDK có sẵn bộ chuyển TTML sang LRC** (`lyrics.FormatLRC`), không phải tự viết.
5. **Không cần Xcode.** SwiftUI app build được bằng Swift Package Manager với Command Line Tools rồi đóng gói thành `.app` bằng script. Cách này cũng tiện cho CI. Muốn debug giao diện bằng Xcode thì vẫn mở được `Package.swift`.
6. Mỗi state dir chỉ nên có một tiến trình ghi (theo tài liệu SDK). App phải đảm bảo không chạy `login`/`logout` song song với `download`.

## Quyết định kỹ thuật trong `amusic-dl`

- Metadata lấy bằng `ampapi.Client` riêng (không cần đăng nhập), còn tải nhạc dùng `amsdk.Session` (cần đăng nhập). Nhờ vậy Preview Tracks chạy được trước khi đăng nhập.
- `alac` = SDK `lossless` giới hạn 48 kHz; `hires` = SDK `hires`; `auto` = yêu cầu `hires` và để SDK tự lùi về mức thấp hơn.
- Mặc định không `--strict`: bài không có mức đã chọn sẽ lùi về mức có sẵn, và `track_done.fallback` ghi lý do.
- Lỗi tạm thời (theo `playback.Diagnose`) được thử lại 2 lần, có tôn trọng `RetryAfter`.
- Lỗi artwork, lyrics hay tag chỉ phát `warning`, không làm hỏng bài đã tải.
