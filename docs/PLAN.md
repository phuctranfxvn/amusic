# amusic: kế hoạch triển khai

Ứng dụng macOS mã nguồn mở (public trên GitHub) để tải nhạc từ link Apple Music. Giao diện tham khảo theo ảnh "Reanipod": các màn hình Download, History, Account, Settings.

**Phạm vi bản 1.0: chỉ phần tải nhạc.** Quản lý iPod, flash firmware và hỗ trợ iPhone để giai đoạn sau (mục 7).

Ngày lập: 2026-12-23

---

## 0. Các quyết định đã chốt

| Câu hỏi | Quyết định |
|---|---|
| Phạm vi | Chỉ tải nhạc từ Apple Music |
| License / phát hành | Mã nguồn mở trên GitHub, cả repo theo **AGPL-3.0** (bắt buộc vì dùng amcore-hiro-go) |
| macOS tối thiểu | **macOS 27** |
| Thiết bị sẽ hỗ trợ sau này | iPod Classic 7G |

---

## 1. Thư viện nền: amcore-hiro-go

| Mục | Thực tế |
|---|---|
| Ngôn ngữ | Go ≥ 1.27.5, thuần Go, không cần CGo, wrapper daemon, ffmpeg hay mp4box. Giải mã FairPlay nằm sẵn trong thư viện |
| License | AGPL-3.0 |
| CLI `amcore` | `login`, `identity`, `accounts`, `check`, `search`, `download <song-id>`, `run <url-or-id> --quality alac\|hires\|lossless\|aac\|atmos --out file.m4a` |
| Giới hạn CLI | Mỗi lần chỉ tải **một bài**. Không có lệnh tải album/playlist, không có file config, không có pattern thư mục, không có progress dạng máy đọc được |
| SDK | Đọc catalog, album, playlist (`session.Playlists().Songs`), lyrics, artwork (cache), tải music video (`DownloadMusicVideo`, **chỉ có trên nhánh main, chưa có trong release v1.9.0**), callback tiến độ (bytes đã ghi / tổng) |
| Chất lượng | `efficient`, `high` (AAC), `lossless` (ALAC), `hires`, `atmos-headphones`, `atmos-speakers`, `ec3`. **Không có AC3**; mục "AC3" trong ảnh sẽ là E-AC-3 (`ec3`) |
| Radio | Chỉ phát, không tải được |
| Tài khoản | Cần Apple ID có gói Apple Music; trạng thái (`device.json`, token) lưu trong state dir |
| Đầu ra | Bài hát: `.m4a`; music video: `.mp4` |

**Hệ quả:** CLI có sẵn không đủ dùng, nên phải viết một helper Go riêng là `amusic-dl` dùng SDK. Helper này nhận link, mở album/playlist ra thành danh sách bài, tải từng bài, gắn tag, artwork, lyrics và in tiến độ dạng JSON để app hiển thị.

---

## 2. Kiến trúc

```
┌──────────────────── amusic.app (SwiftUI, macOS 27) ────────────────────┐
│  Views: Download · History · Account · Settings                        │
│  ViewModels (@Observable)                                              │
│  Services                                                              │
│   ├─ DownloadQueue      (hàng đợi job, giới hạn số job chạy cùng lúc)  │
│   ├─ DownloaderBridge ──(Process + JSON lines)──► amusic-dl            │
│   ├─ AccountService   ──► amusic-dl login/account                      │
│   └─ Store (SwiftData: job, track, lịch sử, cấu hình)                  │
└────────────────────────────────────────────────────────────────────────┘
        Contents/Helpers/amusic-dl   (Go, dùng amcore-hiro-go SDK, universal2)
```

Lý do chọn:
- **SwiftUI native trên macOS 27**: `NavigationSplitView` cho sidebar, `@Observable`, SwiftData; dùng luôn giao diện kính của hệ điều hành mới.
- **Helper chạy trong tiến trình con** thay vì nhúng Go vào app: dễ huỷ job (SIGTERM), log stderr hiện thẳng vào Live Console, helper crash thì app không sập, và cập nhật SDK chỉ cần build lại helper.
- **App không sandbox**, phát hành bằng DMG trên GitHub Releases (Developer ID + notarize). Có thể thêm Homebrew cask sau.

### 2.1 Giao thức với `amusic-dl`

stdout là JSON lines, stderr là log thô.

```
amusic-dl resolve  --url <link> [--storefront vn]
                   → {"type":"resolved","kind":"album","id":…,"title":…,"artist":…,"tracks":[{id,title,artist,duration,qualities[]}]}

amusic-dl download --url <link> --quality aac|alac|hires|atmos|ec3|auto
                   --out-root ~/Music --pattern "{artist}/{album}"
                   [--lyrics] [--artwork] [--sidecars] [--m3u8] [--overwrite]
                   [--tracks id1,id2] [--concurrency 3]

amusic-dl login    --username …        (mật khẩu, mã 2FA đọc từ stdin)
amusic-dl account                      → {"type":"account","email":…,"region":…,"status":"active"}
amusic-dl logout
```

Event của `download`:

| Event | Trường |
|---|---|
| `job_start` | `kind`, `title`, `total_tracks`, `out_dir` |
| `track_start` | `track_id`, `index`, `title` |
| `progress` | `track_id`, `bytes`, `total` |
| `track_done` | `track_id`, `path`, `size`, `quality` |
| `track_skip` | `track_id`, `reason` (đã có file, không có chất lượng yêu cầu…) |
| `track_error` | `track_id`, `code`, `message` |
| `job_done` | `saved`, `skipped`, `failed`, `bytes`, `out_dir` |

Mã thoát: 0 khi thành công (kể cả khi có vài bài lỗi), 1 khi lỗi cả job, 2 khi sai tham số, 3 khi chưa đăng nhập hoặc phiên hết hạn.

### 2.2 Xử lý trong helper

- **Phân tích link**: `music.apple.com/{cc}/song|album|playlist|music-video/...`, và cả link album có `?i=<trackId>` (trường hợp này hiểu là một bài). Link `station` thì báo lỗi rõ là không hỗ trợ.
- **Chọn chất lượng**: `auto` lấy mức cao nhất bài đó có theo thứ tự hires → lossless → aac. Nếu bài không có mức người dùng chọn: lùi về AAC và ghi `track_skip`/cảnh báo, tuỳ cấu hình.
- **Pattern đặt tên**: biến `{artist}`, `{album_artist}`, `{album}`, `{year}`, `{track}`, `{disc}`, `{title}`, `{playlist}`; lọc ký tự không hợp lệ trên macOS (`/`, `:`); tên file mặc định `{disc}-{track:02} {title}.m4a`.
- **Tag**: title, artist, album artist, album, track/disc number, year, genre, copyright, ISRC; nhúng artwork (JPEG 1400–3000 px tuỳ cấu hình); nhúng lyrics (tag `©lyr`), có thể kèm file `.lrc` khi có lyrics đồng bộ thời gian.
- **Sidecars**: `album.json` chứa metadata gốc từ API.
- **M3U8**: với playlist, ghi `<tên playlist>.m3u8` dùng đường dẫn tương đối.
- **Ghi an toàn**: tải ra `*.part`, xong mới đổi tên; nếu không có `--overwrite` thì bỏ qua file đã có.

---

## 3. Chức năng theo màn hình

### 3.1 Download
- Ô nhập nhiều link (mỗi dòng một link) và nút Paste. Kiểm tra link ngay khi nhập và đánh dấu dòng nào không hợp lệ.
- Output folder: thư mục gốc, dropdown pattern (`Artist / Album`, `Album`, `Playlist`, tuỳ chỉnh), nút Choose…, Reset, mở Finder. Có dòng xem trước đường dẫn kết quả.
- Audio Quality: ALAC, Hi-Res, Atmos, E-AC-3, AAC, Auto (chọn một).
- Tuỳ chọn bật/tắt: Lyrics, Artwork, Sidecars, M3U8, Overwrite.
- Preview Tracks: gọi `resolve`, hiện danh sách bài kèm các mức chất lượng có sẵn; bỏ chọn bài trước khi tải.
- Danh sách job:
  - Mỗi job hiện tên, badge chất lượng, trạng thái (Queued/Downloading/Completed/Failed/Cancelled), đường dẫn, dung lượng, thanh tiến độ, số bài x/y, giờ.
  - Các nút: Finder, Retry failed, Cancel, Xoá khỏi danh sách.
  - Phần mở rộng "Tracks (n)" hiện trạng thái từng bài; "Live Console (n)" hiện log thô.
- Nút Clear Finished.
- Thông báo hệ thống khi job xong (UserNotifications).

### 3.2 History
- Danh sách job đã kết thúc, lưu trong SwiftData: link, tên, thời gian, chất lượng, đường dẫn, số bài, dung lượng.
- Tìm kiếm, lọc theo trạng thái; nút Tải lại (đưa link vào lại màn Download), Mở thư mục, Xoá bản ghi.
- Badge số lượng ở sidebar.

### 3.3 Account
- Đăng nhập Apple ID: nhập username và password, sau đó nhập mã 2FA 6 số khi được hỏi.
- Hiện email, region (storefront), trạng thái phiên; nút Check (`amcore check`) và Logout.
- Badge "Session Active" ở chân sidebar.
- Không lưu mật khẩu. Token do SDK giữ trong `~/Library/Application Support/amusic/state` (quyền 0700).

### 3.4 Settings
- Thư mục output mặc định, pattern mặc định, chất lượng mặc định, các tuỳ chọn mặc định (lyrics, artwork…).
- Số job chạy song song (mặc định 1) và số bài tải song song trong một job (mặc định 3).
- Hành vi khi bài không có chất lượng đã chọn: lùi về mức thấp hơn, hoặc bỏ qua bài đó.
- Kích thước artwork, storefront mặc định.
- Nâng cao: đường dẫn helper (để dev trỏ sang bản build riêng), mức log, nút mở thư mục log.

---

## 4. Cấu trúc repo

```
amusic/
├─ LICENSE                   # AGPL-3.0
├─ THIRD_PARTY_NOTICES.md
├─ README.md
├─ app/                      # Swift Package (SwiftUI), macOS 27; đóng gói .app bằng script, không bắt buộc Xcode
│  ├─ amusic/App/            # entry point, sidebar, routing
│  ├─ amusic/Features/       # Download/, History/, Account/, Settings/
│  ├─ amusic/Services/       # DownloaderBridge, DownloadQueue, AccountService
│  ├─ amusic/Models/         # SwiftData models: Job, Track, Preferences
│  └─ amusicTests/
├─ helpers/amusic-dl/        # Go module
│  ├─ cmd/amusic-dl/
│  ├─ internal/link/         # parse URL
│  ├─ internal/naming/       # pattern → path
│  ├─ internal/tagger/       # tag, artwork, lyrics
│  ├─ internal/playlist/     # m3u8
│  └─ internal/events/       # JSON lines
├─ scripts/                  # build universal2 (lipo), codesign, notarize, DMG
└─ .github/workflows/        # CI: go test + build app; release khi push tag
```

---

## 5. Lộ trình

Ước lượng cho một dev quen Swift, biết Go ở mức cơ bản.

| Giai đoạn | Nội dung | Kết quả | Ước lượng |
|---|---|---|---|
| **0. Spike** ✅ | Build `amcore` trên macOS 27 (arm64 + x86_64), login có 2FA, tải một bài AAC, một bài ALAC, một bài Hi-Res; đọc SDK phần album/playlist, lyrics, artwork | Ghi chú kỹ thuật, xác nhận SDK làm được các việc ở mục 2.2 | 2–3 ngày |
| **1. `amusic-dl` lõi** ✅ | Parse link, resolve, download tuần tự, đặt tên theo pattern, event JSON, mã thoát, huỷ bằng SIGTERM | Tải được album/playlist bằng dòng lệnh | 4–5 ngày |
| **2. `amusic-dl` đầy đủ** ✅ | Tag, artwork, lyrics/.lrc, sidecars, M3U8, tải song song, `.part` + overwrite, login/account/logout, unit test | Helper hoàn chỉnh, build universal2 | 4–5 ngày |
| **3. Khung app** ✅ | Swift Package, sidebar, SwiftData, Settings, DownloaderBridge (chạy Process, đọc JSON lines, huỷ) | App chạy được, gọi được helper | 3 ngày |
| **4. Download + History** ✅ | Form nhập link, Preview Tracks, DownloadQueue, danh sách job + Tracks + Live Console, Clear Finished, History, thông báo | Tải được từ UI end-to-end | 5–6 ngày |
| **5. Account** | Màn đăng nhập + 2FA, Check, Logout, badge phiên; xử lý khi phiên hết hạn giữa chừng (mã thoát 3 thì mở màn Account) | Quản lý tài khoản trong app | 2 ngày |
| **6. Hoàn thiện & phát hành** | Xử lý lỗi (mất mạng, hết dung lượng đĩa, link sai, bài bị khoá theo vùng), ký và notarize, DMG, README (hướng dẫn, ảnh chụp, cảnh báo sử dụng), GitHub Actions release | Bản 1.0 public | 3–4 ngày |

Tổng: khoảng 4–5 tuần.

Trạng thái (2026-12-23): giai đoạn 0–4 đã xong, màn Account (giai đoạn 5) đã có bản cơ bản; mọi thứ đã kiểm chứng trừ phần tải thật bằng tài khoản Apple Music (xem [spike-notes.md](spike-notes.md)). Music video tạm thời chưa hỗ trợ vì SDK v1.9.0 chưa có.

### Kiểm thử
- **Go**: unit test cho parse link (đủ các loại link và storefront), pattern → đường dẫn (ký tự lạ, tên trùng), M3U8, chọn chất lượng. Integration test với tài khoản thật chỉ chạy khi bật cờ `AMUSIC_IT=1`, không chạy trên CI.
- **App**: unit test cho DownloaderBridge với một helper giả phát chuỗi event mẫu (thành công, lỗi một bài, huỷ giữa chừng, phiên hết hạn); UI test cho luồng nhập link → preview → tải → xem history.

---

## 6. Rủi ro và lưu ý

| Rủi ro | Mức | Xử lý |
|---|---|---|
| **Điều khoản Apple Music**: tải và giải mã nội dung có DRM có thể vi phạm điều khoản dịch vụ; repo public có thể nhận yêu cầu gỡ (DMCA) | Cao | README ghi rõ chỉ dùng với tài khoản có đăng ký, cho mục đích cá nhân; không đưa file nhạc hay token vào repo, issue hay ảnh chụp |
| SDK amcore hoặc API Apple thay đổi làm hỏng việc tải | Trung bình | Pin version SDK trong `go.mod`; helper cập nhật được mà không phải sửa app |
| Tài khoản bị giới hạn khi tải quá nhiều, quá nhanh | Trung bình | Mặc định tải song song ít bài, có rate limit; cho chỉnh trong Settings |
| Lộ token / thông tin đăng nhập | Trung bình | State dir quyền 0700, không ghi token ra log; Live Console lọc các trường nhạy cảm |
| AGPL-3.0 | Thấp (đã public) | LICENSE AGPL-3.0 cho cả repo, ghi nguồn trong `THIRD_PARTY_NOTICES.md` |

---

## 7. Giai đoạn sau: quản lý iPod (ghi lại để dùng sau)

Phần này chưa làm, chỉ ghi lại những gì đã tìm hiểu.

- **Thiết bị mục tiêu: iPod Classic 7G.** flashpod (davidbarnhart/flashpod) **không dùng được** cho đời máy này: nó chỉ hỗ trợ iPod 1G–4G, còn iPod từ 2007 trở đi cần chữ ký hash58 trong iTunesDB, thứ flashpod không tạo ra.
- **Hướng đề xuất:** viết helper `amusic-pod` dùng **libgpod** (LGPL, có hỗ trợ hash58 qua FireWire GUID trong `SysInfoExtended`). libgpod đã cũ (bản cuối 0.8.3, 2013) nên cần spike để biết có build được trên macOS 27 hay không. Nếu không build được thì tự viết bộ ghi iTunesDB + hash58 bằng Swift, tốn thêm 2–3 tuần.
- **Thuận lợi của Classic 7G:** macOS tự mount ở `/Volumes/...`, không cần quyền root; cắm USB 2.0; phát được AAC, MP3, ALAC 16-bit.
- **Phải chuyển mã khi copy:** Hi-Res → ALAC 16/44.1; Atmos/E-AC-3 → AAC. Dùng `afconvert` có sẵn trong macOS.
- **Cần chuẩn bị từ bây giờ:** ở bản 1.0, lưu sẵn đường dẫn file và metadata của từng bài trong SwiftData, để sau này nút "Copy to iPod" và "Auto-Sync iPod" dùng lại được.
- **Các phần mở rộng khác:** iPod 1G–4G (flashpod), iPhone (libimobiledevice: copy vào app nghe nhạc có bật File Sharing), flash firmware.
