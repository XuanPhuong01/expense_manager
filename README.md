<div align="center">

# 💳 EXPENSE MANAGER

### Thiết kế và xây dựng ứng dụng di động quản lý chi tiêu cá nhân

**Đồ án tốt nghiệp · Kỹ thuật phần mềm · Đại học Kỹ thuật Công nghiệp – Đại học Thái Nguyên**

**Sinh viên thực hiện: Nguyễn Thị Xuân Phương**

Phiên bản ứng dụng: `1.0.0+1` · Bản tích hợp kiểm thử: `c85d715` (10/12/2026)

![Flutter](https://img.shields.io/badge/Flutter-Mobile-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?logo=dart&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-Backend-FFCA28?logo=firebase&logoColor=black)
![Android](https://img.shields.io/badge/Android-Tested-3DDC84?logo=android&logoColor=white)

[Giới thiệu](#giới-thiệu) · [Tính năng](#tính-năng) · [Giao diện](#giao-diện) · [Kiến trúc](#kiến-trúc) · [Cài đặt](#cài-đặt) · [Kiểm thử](#kiểm-thử)

</div>

## Giới thiệu

Expense Manager hỗ trợ người dùng cá nhân, đặc biệt là sinh viên và người đi làm, ghi nhận thu chi, theo dõi số dư, kiểm soát ngân sách và phân tích dòng tiền. Ứng dụng tích hợp nhận dạng văn bản từ hóa đơn để giảm thao tác nhập liệu, đồng thời cho phép người dùng đối chiếu kết quả trước khi lưu.

**Phạm vi:** ứng dụng quản lý chi tiêu bằng VND, được phát triển và kiểm thử trên Android. Không kết nối tài khoản ngân hàng thật, không thực hiện thanh toán và không cung cấp tư vấn đầu tư.

## Tính năng

| Nhóm chức năng | Mô tả |
| --- | --- |
| Xác thực | Đăng ký, đăng nhập, đăng xuất; kiểm tra dữ liệu đầu vào và phân tách dữ liệu theo tài khoản |
| Tổng quan | Tổng số dư, số dư theo nhóm ví, thu chi tháng, ngân sách, giao dịch gần đây; ẩn/hiện số tiền |
| Quản lý ví | Ví tiền mặt, ngân hàng, ví điện tử, tiết kiệm; số dư ban đầu, chỉnh sửa thông tin, chuyển tiền, điều chỉnh số dư, lưu trữ ví và hoàn tác nghiệp vụ được hỗ trợ |
| Giao dịch | Thêm, xem trước, sửa, xóa khoản thu/chi; tìm kiếm, lọc, ghi chú; ghi nhận giao dịch theo ngày do người dùng chọn |
| Danh mục | Danh mục mặc định và danh mục cá nhân |
| OCR một hóa đơn | Chụp/chọn ảnh, phóng to, cắt, xoay, cải thiện ảnh; gợi ý tổng tiền, cửa hàng, ngày hóa đơn và danh mục |
| OCR nhiều hóa đơn | Chọn nhiều ảnh, đối chiếu từng mục hoặc nhanh, chọn ví chung/riêng, kiểm tra số dư, lưu tuần tự từng giao dịch; hỗ trợ chia ảnh theo bố cục có sẵn |
| Kiểm soát trùng lặp | Cảnh báo khả năng trùng hóa đơn; cho phép kiểm tra lại hoặc xác nhận lưu |
| Ngân sách | Hạn mức theo tháng và danh mục, sao chép hạn mức tháng trước, cảnh báo sắp hết/hết/vượt hạn mức, gợi ý mức chi mỗi ngày và xem khoản chi liên quan |
| Thống kê | Lọc theo ví/tháng, biểu đồ ngày/tuần/tháng, cơ cấu chi tiêu, xem chi tiết, so sánh cùng kỳ hoặc toàn tháng |
| Báo cáo | Xuất Excel gồm giao dịch, tổng hợp theo danh mục và theo ví; PDF gồm giao dịch và tổng hợp theo danh mục theo tháng/phạm vi ví |

## Giao diện

Ảnh minh họa từ Android Emulator trong quá trình phát triển và kiểm thử. Một số ảnh thuộc phiên bản trước bản tích hợp cuối; giao diện hiện tại có thêm chức năng và cải tiến được mô tả ở trên.

<div align="center">
<table>
<tr><td align="center"><b>Tổng quan</b></td><td align="center"><b>Lịch sử giao dịch</b></td><td align="center"><b>Ngân sách</b></td></tr>
<tr><td><img src="docs/screenshots/home.png" width="240" alt="Trang chủ tổng quan" /></td><td><img src="docs/screenshots/history.png" width="240" alt="Lịch sử giao dịch" /></td><td><img src="docs/screenshots/budget.png" width="240" alt="Ngân sách theo danh mục" /></td></tr>
<tr><td align="center"><b>Thống kê thu chi</b></td><td align="center"><b>Dòng tiền</b></td><td align="center"><b>Cơ cấu chi tiêu</b></td></tr>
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

Các nhóm dữ liệu cốt lõi (sơ đồ rút gọn, không liệt kê toàn bộ nghiệp vụ ví và danh mục):

```text
users/{uid}/
├── wallets/{walletId}
├── transactions/{transactionId}
└── budgets/{budgetId}        # ID dạng YYYY-MM_categoryKey
```

Mô hình giao dịch gồm `walletId`, `type`, `amount`, `category`, `note` và các trường thời gian:

| Trường | Ý nghĩa |
| --- | --- |
| `createdAt` | Thời điểm tạo giao dịch; không thay đổi khi sửa ngày ghi nhận |
| `occurredAt` | Ngày ghi nhận dùng để phân kỳ thống kê, ngân sách và báo cáo |
| `receiptDate` | Ngày trên hóa đơn, có thể không có và có thể khác ngày ghi nhận |
| `effectiveDate` | Thuộc tính tính toán `occurredAt ?? createdAt`, tương thích giao dịch cũ |

Firestore Security Rules kiểm soát UID sở hữu, dữ liệu hợp lệ và các ràng buộc cập nhật số dư. Giao dịch thông thường không đổi ví hay thời điểm tạo khi sửa. Thay đổi riêng ngày ghi nhận không làm thay đổi số dư hiện tại.

### Nghiệp vụ trọng tâm

**Số dư:** biểu diễn khoản thu bằng giá trị dương, khoản chi bằng giá trị âm. Thêm giao dịch thì cộng giá trị có dấu; sửa thì hoàn tác giá trị cũ và áp dụng giá trị mới; xóa thì hoàn tác giá trị đã lưu. Ghi giao dịch và cập nhật số dư cùng một Firestore Transaction để tránh ghi dở dang.

**OCR:** ảnh → nhận dạng văn bản → phân tích ứng viên → người dùng đối chiếu → kiểm tra khả năng trùng và số dư → lưu giao dịch. Với nhiều hóa đơn, từng mục có thể chọn ví riêng và được lưu tuần tự; không khẳng định cả lô được ghi nguyên tử. Có thể tách ảnh chứa nhiều tờ bằng bố cục và đường chia do người dùng điều chỉnh. Kết quả OCR và cảnh báo trùng chỉ là gợi ý, không chính xác tuyệt đối.

**Thống kê:** tổng thu và tổng chi được tổng hợp theo `effectiveDate` và ví đã chọn. Chênh lệch thu chi không đồng nhất với số dư ví; số dư ban đầu không tính là thu nhập. Chức năng so sánh hỗ trợ hai chế độ:

- **Cùng kỳ:** so sánh các ngày đã kết thúc và cùng độ dài trong hai tháng.
- **Toàn tháng:** so sánh dữ liệu đã ghi nhận đến hiện tại của tháng đang diễn ra với toàn bộ tháng trước; cảnh báo khi hai kỳ có độ dài khác nhau.
- Không tính tỷ lệ thay đổi khi giá trị kỳ trước bằng 0. Việc xem thống kê không thay đổi dữ liệu tài chính.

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

Kết quả ghi nhận ngày **10/12/2026** trên nhánh `main`, commit `c85d715`:

| Hạng mục | Kết quả |
| --- | --- |
| Flutter Analyze | No issues found! |
| Flutter Test | 337/337 lượt kiểm thử thành công (bao gồm 10 test Statistics V2) |
| Firestore Emulator | 55/55 lượt kiểm thử thành công trong lần kiểm thử bảo mật trước khi tích hợp cuối |
| Android Emulator | Đã kiểm tra các luồng chính trên máy ảo Android API 37 |
| Git | Nhánh main đã hợp nhất và đồng bộ với origin/main |

### Một số trường hợp kiểm thử thực tế

| Tình huống | Kết quả quan sát |
| --- | --- |
| Tạo tài khoản mới | Không hiển thị ví, giao dịch hoặc ngân sách của tài khoản cũ trên giao diện |
| Sửa khoản chi từ 72.000đ thành 50.000đ | Tổng số dư tăng 22.000đ |
| Xóa khoản chi 50.000đ | Tổng số dư tăng thêm 50.000đ |
| Đổi ngày ghi nhận khoản chi 80.000đ từ tháng 12 sang tháng 11 | Chi tiêu tháng 12 giảm, tháng 11 tăng tương ứng; số dư không đổi |
| Quét hóa đơn LIKE CAFE | Đối chiếu tổng tiền 540.000đ, lưu giao dịch và cập nhật số dư |
| Quét nhiều ảnh | Đã kiểm tra lưu 5 giao dịch, phân bổ theo ví và cảnh báo thiếu số dư |
| Tách ảnh hai hóa đơn trên/dưới | Đã kiểm tra tách và lưu hai khoản 104.500đ và 216.000đ |
| So sánh cùng kỳ và toàn tháng | Số liệu kiểm thử tất cả ví khớp phép tính; đã kiểm tra ví Momo tháng 11 khi kỳ trước không có dữ liệu |
| Xuất Excel và PDF | Đối chiếu báo cáo tháng 11 và tháng 12 với số liệu giao dịch và thống kê |

Đây là kết quả tại thời điểm ghi nhận, không phải trạng thái CI tự động. Số lượng test không phải độ chính xác OCR, độ bao phủ mã nguồn hay chứng nhận bảo mật tuyệt đối. Các số liệu ví và hóa đơn dùng cho kiểm thử, không phải dữ liệu tài chính thật được xác minh độc lập.

### Đóng gói APK

Sau khi cấu hình Firebase cho môi trường thích hợp và kiểm tra cấu hình ký Android:

```bash
flutter build apk --release
```

Nếu build thành công, file mặc định nằm tại `build/app/outputs/flutter-apk/app-release.apk`. Cần cài đặt và kiểm thử bản release trước khi phân phối; hiện chưa xác nhận kết quả build/cài đặt bản APK cuối.

## Hạn chế và hướng phát triển

- OCR phụ thuộc chất lượng ảnh, ngôn ngữ, bố cục và độ rõ của hóa đơn; cần đối chiếu trước khi lưu và mở rộng tập dữ liệu đánh giá.
- Hỗ trợ quét nhiều ảnh riêng và tách ảnh theo bố cục định sẵn. Nhận diện tự động số tờ và tách chính xác ba, bốn hóa đơn hoặc hóa đơn chồng lấn chưa ổn định; đây là hướng cải tiến, không cam kết xử lý thành công mọi bố cục.
- Cần kiểm thử thêm trên thiết bị Android thật, đo hiệu năng ở chế độ profile/release và đánh giá tình huống mạng yếu hoặc mất kết nối.
- Có thể tiếp tục cải thiện gợi ý danh mục, xử lý ảnh, khả năng phát hiện trùng, phân tích xu hướng và trình bày báo cáo.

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
