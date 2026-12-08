# Phan Anh Khôi — trạng thái phát triển

Cập nhật 2026-12-08; baseline main `fa6505b19c20d3b16f715eb097333426b4622af910cb44cea3b61237ec7194c8`.
Làm trên nhánh `audit/branding-identity-pr`; không sửa main. Repo công khai.

## Bằng chứng đã đọc

- README, workflow `.github/workflows/ipa.yml`, cả hai nhánh main và ipa-expanded: chỉ có IPA biên dịch, Python đóng gói và Bash ký; không có Xcode project/Swift/Objective-C/Rust hoặc điểm tích hợp runtime được tài liệu hóa. Tên `.swift` trong symbol không phải source.
- Actions gần nhất trước thay đổi: [run 48070086752](https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48070086752), job 147490293406. Đã đọc log: 12 test qua, 13 ảnh qua, ZIP hợp lệ, executable/framework nguyên vẹn; ký và upload signed bị skip. Không phải kiểm thử iOS.
- Upstream ghi trong binary `https://github.com/milanvudev/MilYan-Music-iOS`: API trả 404 với kết nối hiện tại ngày 2026-12-08; chưa lấy được source tương ứng. Không suy diễn repo bị xóa hay có quyền truy cập.

## Thực hiện và kiểm thử cục bộ

Các lệnh dưới chạy từ root repo. Đầu ra cục bộ đặt ngoài repo tại `/workspace/scratch/pak-baseline`.

| Hạng mục | Tệp sửa trong PR | Lệnh/bước thử | Kết quả và giới hạn |
|---|---|---|---|
| Bảo toàn gốc | Không sửa `MilYan.ipa`, `LICENSE` | `sha256sum MilYan.ipa`; `git diff -- MilYan.ipa LICENSE` | SHA-256 `b63a24b135e9f7f32af38573619b3814bf17bf1eee5493dd5db2a382b57426fd`; không có diff |
| Thương hiệu đã có | Siết `tools/verify_rebrand.py` | `python3 tools/rebrand.py MilYan.ipa /workspace/scratch/pak-baseline/expanded`; đóng ZIP Payload bằng Python zipfile; chạy verifier như bên dưới | Phan Anh Khôi ở CFBundleName/DisplayName; camera permission dùng tên mới; 8 icon, 2 logo và 3 launch PNG qua CRC/dimensions. Đã mở xem logo 300px và launch 750×1334; chưa xem trên iPhone |
| Kiểm tra metadata/ảnh | `tools/verify_rebrand.py` | `python3 tools/verify_rebrand.py MilYan.ipa /workspace/scratch/pak-baseline/unsigned.ipa /workspace/scratch/pak-baseline/expanded/manifest.json` | Qua; metadata chỉ được thay đúng khóa cho phép; danh sách ảnh phải khớp IPA gốc; executable và mọi tài nguyên không được phép sửa giữ nguyên byte |
| Bundle ID/launch/nhãn cũ | Thêm `tools/audit_ipa.py` | `python3 tools/audit_ipa.py MilYan.ipa /workspace/scratch/pak-baseline/unsigned.ipa /workspace/scratch/pak-baseline/audit.json` | Qua kiểm tra cấu trúc; KHÔNG xác nhận chữ ký hay tương thích Bundle ID runtime |
| Regression | `tools/test_rebrand.py` | `python3 tools/test_rebrand.py`; `python3 -m py_compile tools/*.py`; `bash -n tools/sign.sh` | 15 test qua; thêm kiểm tra Mach-O bị cắt và thiếu bằng chứng danh tính; cú pháp qua |
| Chặn ký công khai | `tools/sign.sh`, workflow | `CI=true bash tools/sign.sh` | Thoát 1 trước đọc khóa; workflow không chứa bước ký, secret hay upload signed. Local script không còn coi entitlement trống là `{}` hợp lệ |
| CI đúng revision | `.github/workflows/ipa.yml` | PR event; checkout revision được chạy thay vì hardcode main | Job đóng gói chỉ có contents:read; publish-expanded là job riêng chỉ main, không chạy trong PR; CI PR qua, xem run bên dưới |
| Tài liệu và file sinh | `README.md`, `.gitignore`, tài liệu này | `git diff --check`; xem diff | Không đưa build, pycache hoặc thông tin ký lên repo |

## Kết quả audit IPA

- Metadata đổi `com.milyan.music` → `com.phamanhkhoi.music`; chưa xác minh đăng ký Apple, team, profile, keychain group, dịch vụ xác thực hay đường dẫn lưu dữ liệu. Binary vẫn chứa Bundle ID cũ; không thay chuỗi binary.
- Mach-O arm64: cryptid 0; signature superblob có slot 0, 2, 4096; không có XML entitlement slot 5, DER slot 7, CMS slot 65536. Đây chỉ là đọc cấu trúc, không kiểm tra tính hợp lệ chữ ký. Không có embedded.mobileprovision gốc để đối chiếu. Chưa xác minh danh tính hoặc nơi lưu khóa ký riêng tư. Signing bị chặn, chưa tạo IPA đã ký.
- 3 launch PNG: 640×1136, 750×1334, 1242×2208. Cả 3 tệp trong LaunchScreen.storyboardc giữ nguyên byte. NIB tham chiếu `MilYanLogo`; ảnh @2x/@3x đã đổi nội dung. Giữ tên resource và `MilYan.SceneDelegate`, executable MilYan để không phá liên kết runtime. Chưa xác nhận storyboard hiển thị thực tế hoặc cache launch của iOS.
- Các chuỗi UI ứng viên còn trong executable: `Welcome to MilYan`, `Welcome to MilYan!`, `Delete MilYan account?`, `MilYan Account`, `MilYan development`, `MilYan source code`. Có cả chuỗi dịch nhúng về account, backup và credit. Đây là bằng chứng tĩnh, không khẳng định mọi chuỗi đang hiển thị trên thiết bị. Cần source để sửa phần thương hiệu trong onboarding/account/settings; giữ ghi công MilYan/MilanVu/Minhhozhang/Mochy Music và GPL-3.0.

## Phần còn thiếu — chưa viết mã runtime

Thứ tự tiếp theo khi có source Swift/UIKit và Xcode project đúng bản 0.18.21 (160), metadata MochyBuildCommit 8839dc8:

1. Nút bấm: cần controller/action và kiểm thử từng hành động.
2. Tab kính lỏng: cần tab bar/layout, kiểm tra khả năng tương thích iOS 12.2 và accessibility.
3. Mini-player: cần liên kết state phát nhạc thật và chuyển màn hình.
4. Cài đặt: cần model lưu lựa chọn và giao diện thực tế.
5. Âm lượng riêng: dùng gain của player/mixer trong app, không dùng MPVolumeView hoặc đổi âm lượng iPhone; cần thử âm lượng hệ thống trước/sau và khi đổi route.
6. Cache: cần pipeline tải, quyền truy cập nguồn nhạc, giới hạn dung lượng, eviction và xử lý lỗi.
7. Phát nhạc: cần player/session, nguồn hợp lệ, thử nền/khóa màn hình/tai nghe/lỗi mạng. Không triển khai bypass login hoặc quyền dịch vụ.
8. Rust chỉ sau khi có ABI/build target/điểm gọi rõ ràng; hiện chưa tích hợp. Chưa đo CPU/RAM/FPS, không công bố số.

## Tách trạng thái nghiệm thu

- **Đã viết mã:** kiểm tra đóng gói chặt hơn, audit tĩnh, CI cho PR và chặn ký CI. Branding của baseline được xác minh lại; không tuyên bố triển khai lại UI.
- **CI mới:** [run 48071442709 — success](https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48071442709), PR #1, code head `ba7a5bc25d0a2948c69d6a5f6eb4ed3df20bef8e4fcf1ec218766b6df913d818`. Đã đọc job log 147495037067: 15 test, verifier IPA thật, audit, hai upload đều qua; publish-expanded bị skip; không có bước ký. Commit tiếp theo chỉ cập nhật bằng chứng trong tài liệu.
- **Artifact unsigned:** [ZIP 16172845795](https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48071442709/artifacts/16172845795). Connector tải được; `gh run download` trong Cloud gặp 403 ở blob storage, nên tải qua URL do connector trả về bằng urllib. Đã tải 19,781,455 byte, kiểm CRC ZIP, chạy lại verifier và audit trên IPA tải xuống: qua, audit khớp CI. SHA-256 ZIP `1a8cbfc6e7091557a9b7da0f7b26aa0542ce340f769232d359065879473e2e21`. Chỉ chứa IPA unsigned, manifest, verification, audit và load commands; không phải ZIP đã ký.
- **Kiểm tra âm tính bổ sung:** sửa camera label trở về MilYan rồi cập nhật hash manifest để tự khớp vẫn bị verifier từ chối `Unexpected metadata modification`; bỏ một ảnh khỏi manifest bị từ chối `Image inventory mismatch`. YAML parse và kiểm tra điều kiện PR/quyền đọc/không secret: qua. Các fixture giả mạo chỉ nằm trong scratch, không commit.
- **iPhone:** chưa thử cài, chưa mở app, chưa thử UI/âm lượng/cache/playback.
- **Giao bản ký:** chưa ký, chưa có ZIP chứa IPA đã ký để giao. Chỉ được làm trong môi trường riêng sau xác minh identity/profile/private storage và migration; phải kiểm tra chữ ký, tải được artifact và báo riêng kết quả cài đặt. Không đưa chứng chỉ, mật khẩu, profile hay artifact chứa chúng lên repo/CI công khai. IPA unsigned không phải bản cài đã kiểm chứng.


PR để review: https://github.com/kings9vippro/Phan-Anh-Khoi/pull/1 — chưa merge. Các sửa đổi hiện tại không can thiệp âm lượng iPhone vì chưa có code runtime được sửa.

## Kiểm tra sâu và gói bàn giao — lượt tiếp theo 2026-12-08

| Hạng mục | Tệp sửa | Lệnh/bước thử | Kết quả |
|---|---|---|---|
| Toàn bộ tệp và liên kết binary | `tools/deep_inspect.py` | Inventory ZIP, SHA-256 từng tệp, parse load commands arm64 của mọi Mach-O | 68 tệp ở IPA derivative, 42 Mach-O (app + 41 dylib), không có source; 30 đường dẫn `.swift` nhúng chỉ là gợi ý symbol |
| Phân loại thư viện | `tools/deep_inspect.py` | Đọc LC_LOAD_DYLIB/LC_LOAD_WEAK_DYLIB và LC_RPATH | Phân biệt thư viện bắt buộc/weak, bundled/system/chưa xác minh runtime. App có rpath `/usr/lib/swift`, `@executable_path/Frameworks`. Không xóa thư viện; không coi weak dependency không bundled là lỗi chắc chắn |
| ZIP bàn giao có kiểm chứng | `tools/package_release.py`, `README.md`, workflow | `python3 tools/package_release.py MilYan.ipa /workspace/Phan-Anh-Khoi-delivery-v2` | Qua ở lượt chạy đầu; đã mở ZIP đọc lại từng tệp; IPA qua verifier/audit. Bản cuối chạy tại `/workspace/Phan-Anh-Khoi-delivery`; kết quả và checksum đi cùng ZIP |
| Regression parser | `tools/test_rebrand.py`, workflow | `python3 tools/test_rebrand.py`; `python3 -m py_compile tools/*.py`; `bash -n tools/sign.sh`; `git diff --check` | 18 test qua; thêm case weak load, kiến trúc sai, string offset sai. Cú pháp/diff qua |
| Ký thật | Không thêm tài sản ký | `environment_status`, `uname -s`, kiểm tra có `codesign` và tên tệp tài sản ký trong workspace (không đọc nội dung) | Linux, không có codesign; environment không khai báo secret; không tìm thấy p12/pfx/mobileprovision trong phạm vi kiểm tra. Chưa có danh tính/profile/nơi lưu khóa riêng được xác minh; chưa ký |

Không có source hoặc điểm tích hợp runtime mới được tìm thấy trong tệp. Không sửa binary, tên lớp runtime, âm lượng hệ thống hay hành vi playback. Giữ nguyên IPA gốc và LICENSE. Các nhãn cũ nhúng trong executable vẫn cần source để sửa an toàn.

CI cho lượt bổ sung sẽ được liên kết qua PR #1 và phần bằng chứng bên dưới. CI chỉ tạo artifact **unsigned-review**, không ký hoặc tải lên tài sản ký. Đã hỏi người dùng về môi trường ký riêng, không yêu cầu gửi chứng chỉ/khóa/mật khẩu vào chat hoặc repo.


### ESign và bằng chứng CI bổ sung

Người dùng cho biết môi trường ký là **ESign**. Cloud hiện không có kết nối điều khiển iPhone/ESign; chưa đọc hoặc xác minh chứng chỉ/profile trong ứng dụng đó. Không thể tự ký từ Cloud bằng cấu hình nằm trên iPhone. `docs/ESIGN.md` hướng dẫn nhập IPA, xác minh danh tính/profile và kiểm tra riêng chữ ký/cài đặt; được đưa vào ZIP. Không đưa dữ liệu ký lên repo.

CI của code kiểm tra sâu: https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48072860960 — tại thời điểm ghi còn chờ runner macOS. Kết quả local: 18 test, syntax, verifier, audit và kiểm tra toàn bộ checksum ZIP đều qua. Bản ZIP trước hướng dẫn ESign đã đọc lại đủ 8 tệp, CRC và checksum qua; bản bàn giao cuối có thêm `ESIGN.md` và được đóng lại bằng cùng công cụ ở `/workspace/Phan-Anh-Khoi-ESign-delivery`. Chưa ký, chưa kiểm thử iPhone. CI mới nhất luôn được hiển thị trong PR #1; không dùng trạng thái queued làm bằng chứng CI đã qua.
