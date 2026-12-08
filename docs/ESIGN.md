# Nhập bản Phan Anh Khôi vào ESign

Gói này chứa **IPA unsigned**, chưa ký Apple, chưa thử cài hay chạy trên iPhone. Agent không truy cập iPhone hoặc chứng chỉ bên trong ESign; kết quả đóng gói không phải kết quả ký/cài đặt.

1. Giải nén ZIP trong ứng dụng Tệp để lấy `Phan-Anh-Khoi-unsigned.ipa`, rồi nhập IPA đó vào ESign trên iPhone. Giữ chứng chỉ, private key và mật khẩu trên thiết bị/môi trường riêng của bạn.
2. Trước khi ký, kiểm tra trong ESign: chủ thể chứng chỉ đúng danh tính được phép dùng, chứng chỉ còn hạn; provisioning profile thuộc cùng team/chứng chỉ, còn hạn và bao phủ `com.phamanhkhoi.music`. Với development/ad hoc, profile cần chứa UDID thiết bị cài. Không gửi chứng chỉ, profile, khóa hoặc mật khẩu lên repo/CI công khai.
3. Bundle ID trong metadata đã là `com.phamanhkhoi.music`, nhưng binary gốc vẫn có định danh cũ. Không thay chuỗi hàng loạt, executable hoặc lớp `MilYan.SceneDelegate`. Nếu profile/entitlement không khớp, cần giải quyết migration trước khi ký; không thể khẳng định tương thích chỉ từ metadata mới.
4. Khi các thông tin đã khớp, ký bằng danh tính/profile đã xác minh trong ESign. Chỉ coi là bản đã ký sau khi kiểm tra lại thông tin chữ ký, Bundle ID, team và profile của IPA xuất ra. Kiểm tra chữ ký đầy đủ bằng `codesign --verify --deep --strict` cần môi trường Mac được cấp quyền; agent chưa thực hiện bước này trên bản ESign xuất ra.
5. Thử cài/mở app trên iPhone và ghi riêng kết quả. Kiểm tra tên/icon, launch, onboarding, phát nhạc và âm lượng hệ thống trước/sau. Các tính năng UI/player mới chưa được triển khai vì thiếu source. Cài thành công không tự chứng minh mọi tính năng đều đúng.

Không tải bản đã ký kèm provisioning profile lên Actions công khai. Nếu xuất bản ký để bàn giao, lưu riêng tư, kiểm chữ ký và thử tải ZIP trước khi gọi đó là bản phát hành đã ký. Chưa có ZIP đã ký do agent tạo hoặc xác minh.
