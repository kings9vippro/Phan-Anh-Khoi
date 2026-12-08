# Phan Anh Khôi — trạng thái phát triển

Căn cứ: cây main và ipa-expanded, manifest và kiểm tra binary của bản R2; không có dự án Swift/UIKit hay Rust.

| Hạng mục | Trạng thái |
|---|---|
| IPA gốc | Giữ nguyên |
| Tên ngoài màn hình chính | Đã thực hiện ở metadata |
| Bundle ID com.phamanhkhoi.music | Đã triển khai ở metadata; chưa kiểm tra runtime/đăng ký Apple |
| 8 icon + 2 logo | Đã thay và kiểm thử đóng gói trước đây |
| 3 ảnh launch PNG | Đã triển khai; cần kết quả CI và kiểm tra thiết bị |
| Launch storyboard | Chưa sửa |
| Credit nội bộ | Chưa sửa; giữ ghi công gốc |
| Tên lớp Swift và executable | Giữ nguyên để tránh hỏng liên kết runtime |
| Nút bấm, tab bar, mini player, settings | Chưa triển khai |
| Âm lượng trong app, playback, cache | Chưa triển khai |
| Rust / đo CPU RAM | Chưa triển khai |
| Guest playback | Chưa triển khai; chỉ nguồn được phép |
| Ký và chạy trên thiết bị | Chưa thực hiện; cần mã nguồn, identity migration và cấu hình ký |

Binary R2 chứa 10813 lần chuỗi ASCII không phân biệt hoa thường milyan (bao gồm symbol/metadata), 4 lần minhhozhang, 1 lần com.milyan.music. Đây là thống kê byte, không phải số nhãn giao diện. Không thay thế toàn cục trong binary. `MilYan.SceneDelegate` là định danh runtime; không đổi khi chưa có mã nguồn tương ứng.

Kiểm thử chấp nhận: log CI phải xác nhận; không suy diễn tốc độ, tính năng hay cài đặt từ kết quả đóng gói. Cần Xcode project/source chính xác để làm tiếp UI và playback. Không gọi unsigned IPA là bản cài đặt.
