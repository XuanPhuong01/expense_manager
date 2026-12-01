<div align="center">

# 💳 EXPENSE MANAGER

### Thiết kế và xây dựng ứng dụng di động quản lý chi tiêu cá nhân

**Đồ án tốt nghiệp · Kỹ thuật phần mềm · Đại học Kỹ thuật Công nghiệp – Đại học Thái Nguyên**
**Nguyễn Thị Xuân Phương, MSSV: K225480106054.**
![Flutter](https://img.shields.io/badge/Flutter-Mobile-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?logo=dart&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-Backend-FFCA28?logo=firebase&logoColor=black)
![Android](https://img.shields.io/badge/Android-Tested-3DDC84?logo=android&logoColor=white)

[Giới thiệu](#giới-thiệu) · [Tính năng](#tính-năng) · [Giao-diện](#giao-diện) · [Kiến trúc](#kiến-trúc) · [Cài đặt](#cài-đặt) · [Kiểm thử](#kiểm-thử)

</div>

## Giới thiệu

Expense Manager hỗ trợ người dùng cá nhân, đặc biệt là sinh viên và người đi làm, ghi nhận thu chi, theo dõi số dư, kiểm soát ngân sách và phân tích dòng tiền. Ứng dụng tích hợp nhận dạng văn bản từ hóa đơn để giảm thao tác nhập liệu, đồng thời cho phép người dùng đối chiếu kết quả trước khi lưu.

**Phạm vi:** ứng dụng quản lý chi tiêu bằng VND, được phát triển và kiểm thử trên Android. Không kết nối tài khoản ngân hàng thật, không thực hiện thanh toán và không cung cấp tư vấn đầu tư.

## Tính năng

| Nhóm chức năng | Mô tả |
| --- | --- |
| Xác thực | Đăng ký, đăng nhập, đăng xuất và phân tách dữ liệu theo tài khoản |
| Quản lý ví | Ví tiền mặt, ngân hàng; số dư ban đầu, số dư hiện tại và chỉnh sửa thông tin ví |
| Giao dịch | Thêm, sửa, xóa khoản thu/chi; phân loại, ghi chú, tìm kiếm và xem lịch sử |
| OCR hóa đơn | Chụp/chọn ảnh, cắt, xoay, tăng tương phản; gợi ý tổng tiền, cửa hàng, ngày hóa đơn và danh mục |
| Kiểm soát trùng lặp | Cảnh báo hóa đơn có khả năng trùng; cho phép quay lại kiểm tra hoặc xác nhận lưu |
| Ngân sách | Hạn mức tháng theo danh mục, cảnh báo mức sử dụng và gợi ý mức chi tham khảo |
| Thống kê | Lọc theo ví/tháng, biểu đồ ngày/tuần/tháng, bật/tắt thu và chi, xem chi tiết, so sánh cùng kỳ |
| Báo cáo | Xuất dữ liệu thu chi theo tháng và phạm vi ví dưới dạng Excel/PDF |

## Giao diện

Ảnh chụp từ Android Emulator trong quá trình kiểm thử, sử dụng dữ liệu minh họa. Các ảnh đã được cắt bỏ khung máy ảo và cửa sổ máy tính.

<div align="center">
<table>
<tr><td align="center"><b>Tổng quan</b></td><td align="center"><b>Lịch sử giao dịch</b></td><td align="center"><b>Ngân sách</b></td></tr>
<tr><td><img src="docs/screenshots/home.png" width="240" alt="Trang chủ tổng quan" /></td><td><img src="docs/screenshots/history.png" width="240" alt="Lịch sử giao dịch" /></td><td><img src="docs/screenshots/budget.png" width="240" alt="Ngân sách theo danh mục" /></td></tr>
<tr><td align="center"><b>Thống kê V6</b></td><td align="center"><b>Dòng tiền</b></td><td align="center"><b>Cơ cấu chi tiêu</b></td></tr>
<tr><td><img src="docs/screenshots/statistics.png" width="240" alt="Tổng quan thống kê" /></td><td><img src="docs/screenshots/cash-flow.png" width="240" alt="Biểu đồ dòng tiền" /></td><td><img src="docs/screenshots/categories.png" width="240" alt="Danh mục tương tác" /></td></tr>
</table>
</div>

## Kiến trúc

```mermaid
flowchart TD
    U[Người dùng] --> UI[Flutter UI: screens và app shell]
    UI --> AUTH[Firebase Authentication]
    UI --> S[Services / nghiệp vụ]
    UI --> DB[(Cloud Firestore)]
    S --> DB
    S --> B[BalanceCalculator]
    UI --> OCR[Google ML Kit OCR]
    OCR --> P[Phân tích văn bản / gợi ý dữ liệu]
    P --> C[Người dùng đối chiếu]
    C --> S
    S --> E[Excel / PDF]
    R[Firestore Security Rules] -. kiểm soát truy cập .-> DB
```

Sơ đồ khái quát: một số màn hình truy vấn Firestore trực tiếp; các nghiệp vụ và phép tính dùng chung được tổ chức trong `services` và `utils`.

### Công nghệ

| Công nghệ | Vai trò |
| --- | --- |
| Flutter, Dart | Giao diện và xử lý ứng dụng |
| Firebase Auth | Xác thực, nhận diện người dùng |
| Cloud Firestore | Lưu trữ tài liệu NoSQL, truy vấn và đồng bộ |
| Firestore Transaction / Security Rules | Cập nhật dữ liệu nguyên tử và kiểm soát quyền truy cập |
| Google ML Kit Text Recognition, image_picker | Nhận dạng văn bản và lấy ảnh hóa đơn |
| excel_community, pdf, printing, share_plus | Tạo, xem hoặc chia sẻ báo cáo |
| flutter_test, flutter_lints | Kiểm thử và phân tích mã nguồn |

### Tổ chức mã nguồn

```text
lib/
├── main.dart                  # Khởi tạo Firebase, điều hướng theo xác thực
├── screens/                  # Màn hình và thanh điều hướng
├── theme/                    # Giao diện dùng chung
├── models/                   # Mô hình dữ liệu
├── services/                 # Xử lý giao dịch, ngân sách, báo cáo
└── utils/                    # Tính số dư, phân tích OCR và cảnh báo trùng
 test/                        # Kiểm thử Flutter
 security_tests/              # Mã kiểm thử quy tắc Firestore
 firestore.rules              # Quy tắc truy cập
 pubspec.yaml                 # Cấu hình thư viện
```

### Dữ liệu Firestore

```text
users/{uid}/
├── wallets/{walletId}
├── transactions/{transactionId}
└── budgets/{budgetId}        # ID dạng YYYY-MM_categoryKey
```

Các giao dịch lưu `walletId`, `type`, `amount`, `category`, `note`, `createdAt`. Ngày hóa đơn được ghi trong ghi chú, khác với thời điểm tạo giao dịch. Quy tắc Firestore kiểm tra UID sở hữu, kiểu dữ liệu và sự nhất quán khi thay đổi số dư. Bản hiện tại không cho xóa ví qua Security Rules; không chuyển ví hoặc thay đổi ngày tạo khi sửa giao dịch.

### Nghiệp vụ trọng tâm

**Số dư:** biểu diễn khoản thu bằng giá trị dương, khoản chi bằng giá trị âm. Thêm giao dịch thì cộng giá trị có dấu; sửa thì hoàn tác giá trị cũ và áp dụng giá trị mới; xóa thì hoàn tác giá trị đã lưu. Ghi giao dịch và cập nhật số dư cùng một Firestore Transaction để tránh ghi dở dang.

**OCR:** ảnh → nhận dạng văn bản → phân tích ứng viên → người dùng kiểm tra → kiểm tra khả năng trùng → lưu giao dịch. Kết quả OCR không được xem là chính xác tuyệt đối. Cảnh báo trùng là gợi ý dựa trên dữ liệu giao dịch, không phải kết luận chắc chắn.

**Thống kê:** tổng thu và tổng chi được tổng hợp theo kỳ và ví đã chọn. Chênh lệch thu chi không đồng nhất với số dư ví. So sánh cùng kỳ dùng khoảng thời gian tương ứng và không tính phần trăm thay đổi khi mẫu số bằng 0.

**Ngân sách:** hạn mức được lưu riêng theo tháng/danh mục; số đã chi được tính từ giao dịch. Việc đặt hạn mức không làm thay đổi số dư ví.

## Cài đặt

### Yêu cầu

- Flutter SDK tương thích với Dart `^3.13.5` (xem `pubspec.yaml`).
- Android SDK, Android Studio hoặc VS Code, thiết bị Android/máy ảo.
- Git và một Firebase project được cấu hình Authentication (email/password), Cloud Firestore.

```bash
git clone https://github.com/XuanPhuong01/expense_manager.git
cd expense_manager
flutter pub get
flutter devices
flutter run
```

Nếu cần cấu hình Firebase riêng, dùng Firebase project thử nghiệm do người chạy sở hữu, tạo lại cấu hình FlutterFire cho Android và triển khai `firestore.rules` **chỉ vào project thử nghiệm đó**. Không sử dụng tài khoản thật hoặc cơ sở dữ liệu của người khác. Không đưa mật khẩu, service-account key, dữ liệu tài chính cá nhân hoặc thông tin nhạy cảm vào repository.

## Kiểm thử

```bash
flutter analyze
flutter test
```

Kết quả được ghi nhận trên môi trường phát triển ngày **30/11/2026**, tại phiên bản mã nguồn `cbc87fb`:

| Hạng mục | Kết quả |
| --- | --- |
| Flutter Analyze | No issues found! |
| Flutter Test | 178 ca kiểm thử thành công |
| Android Emulator | Chạy được giao diện, kiểm tra các luồng chính |

Đây là kết quả kiểm thử tại thời điểm ghi nhận, không phải trạng thái CI tự động. Số lượng test không phải tỷ lệ chính xác OCR hoặc tỷ lệ bao phủ mã nguồn.

Một số tình huống thực tế đã đối chiếu: nhận dạng tổng tiền 225.000đ của hóa đơn VINH NGUYEN RES, chọn ứng viên 416.147đ của hóa đơn Co.opmart, cảnh báo trùng và quay lại không ghi thêm giao dịch, cập nhật số dư sau khoản thu, thống kê cùng kỳ không có giao dịch tháng trước.

## Hạn chế và hướng phát triển

- OCR phụ thuộc chất lượng ảnh, cách bố trí hóa đơn và kết quả nhận dạng; cần tập dữ liệu đánh giá lớn hơn.
- Cần mở rộng kiểm thử trên thiết bị Android thực tế và đo hiệu năng ở chế độ profile/release.
- Cần kiểm thử thêm các tình huống mạng yếu, so sánh hai kỳ có dữ liệu và quy trình xuất báo cáo.
- Có thể cải thiện trải nghiệm quản lý ngân sách và bố cục báo cáo trong các phiên bản sau.

## Tài liệu tham khảo

- [Flutter Documentation](https://docs.flutter.dev/)
- [Dart Documentation](https://dart.dev/)
- [Firebase Authentication](https://firebase.google.com/docs/auth)
- [Cloud Firestore](https://firebase.google.com/docs/firestore)
- [Firestore Transactions](https://firebase.google.com/docs/firestore/manage-data/transactions)
- [Firestore Security Rules](https://firebase.google.com/docs/firestore/security/get-started)
- [Google ML Kit Text Recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android)

---

<div align="center">Expense Manager · Đồ án tốt nghiệp 2026</div>
