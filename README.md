# Phiếu kho Túc Tắc Tea

App nội bộ cho quán: nhân viên gửi phiếu (nhập hàng, kiểm kê, hư hỏng, hủy đơn POS), chủ hoặc quản lý duyệt. Có lịch sử, danh mục hàng có màu theo nhóm, nhật ký thay đổi và xuất Excel.
Sapo FnB vẫn là hệ thống bán hàng và tự trừ kho. App này lo phần duyệt phiếu ngoài bán hàng.

- Giao diện: GitHub Pages (file tĩnh trong repo này)
- Đăng nhập, dữ liệu, phân quyền: Supabase (gói miễn phí)

## Vai trò

| Vai trò | Xem phiếu | Gửi phiếu | Duyệt / từ chối | Sửa danh mục | Cấp quyền | Xem nhật ký |
|---|---|---|---|---|---|---|
| Chủ quán | ✓ | ✓ | ✓ (cả phiếu của mình, mở lại phiếu đã xử lý) | ✓ | ✓ | ✓ |
| Quản lý | ✓ | ✓ | ✓ (không tự duyệt phiếu của mình) | ✓ | | ✓ |
| Nhân viên | ✓ | ✓ (rút lại khi còn chờ duyệt) | | | | |
| Chỉ xem | ✓ | | | | | |
| Chờ cấp quyền | | | | | | |

Các quy tắc được khóa ngay trong cơ sở dữ liệu, không chỉ trên giao diện:
- Đã gửi phiếu thì không ai sửa được nội dung.
- Từ chối phải ghi lý do. Phiếu hủy đơn và phiếu hư hỏng phải ghi lý do.
- Người duyệt và thời điểm duyệt được hệ thống tự ghi, không khai tay được.
- Mọi thay đổi được ghi vào nhật ký, và không ai xóa được nhật ký.

## Cài đặt (làm 1 lần)

### 1. Tạo cơ sở dữ liệu Supabase
1. Vào https://supabase.com, đăng ký và bấm **New project**. Chọn Region **Southeast Asia (Singapore)** rồi đặt mật khẩu database (lưu lại).
2. Mở **SQL Editor** → **New query**, dán toàn bộ file [`supabase/schema.sql`](supabase/schema.sql) rồi bấm **Run**.
3. Tạo một query mới, dán file [`supabase/seed_hang.sql`](supabase/seed_hang.sql) rồi bấm **Run**. Bước này nạp 128 mặt hàng.
4. Vào **Authentication → URL Configuration** và đặt **Site URL** = `https://edward-05.github.io/tuctactea-khohang/`.
5. Vào **Project Settings → API** (hoặc nút **Connect**) và chép **Project URL** cùng khóa **anon / publishable**.

### 2. Điền cấu hình
Mở file `config.js`, điền `url` và `anonKey` (đã điền sẵn cho project tuctactea-kho), rồi lưu (commit).
Khóa anon được phép để công khai. **Không bao giờ** dán khóa `service_role` / `secret` vào đây.

### 3. Bật GitHub Pages
Vào repo → **Settings → Pages** → Source: **Deploy from a branch**, Branch: `main` / `(root)` → **Save**.
Link app: https://edward-05.github.io/tuctactea-khohang/

### 4. Tạo tài khoản
1. **Chủ quán đăng ký trước tiên.** Người đăng ký đầu tiên tự động có vai trò Chủ quán.
2. Gửi link cho quản lý và nhân viên để họ tự đăng ký. Họ sẽ ở trạng thái *Chờ cấp quyền* và chưa thấy gì.
3. Chủ quán vào tab **Nhân sự** và chọn vai trò cho từng người.

App đăng nhập bằng **tên đăng nhập** (vd `lan.thungan`); bên dưới app tự đổi thành email nội bộ `lan.thungan@tuctactea.app`, nên **Confirm email** phải tắt (đã tắt).

### Email thật + mã OTP
- Mỗi người vào tab **Tài khoản**, nhập email, nhận mã 6 số để xác nhận. Tên đăng nhập vẫn giữ nguyên và vẫn đăng nhập bằng mật khẩu được.
- Quên mật khẩu: bấm **Đăng nhập bằng mã email**, nhập tên đăng nhập hoặc email, nhận mã, vào rồi đổi mật khẩu ở tab Tài khoản.
- Cài đặt Supabase cần có: SMTP riêng (Brevo, miễn phí 300 email/ngày) ở **Authentication → Emails → SMTP Settings**; tắt **Secure email change**; mẫu email *Magic Link* và *Change Email Address* có `{{ .Token }}` để hiện mã 6 số.
- Hàm `email_dang_nhap` cho màn đăng nhập tra email theo tên đăng nhập; ai biết tên đăng nhập sẽ thấy được email tương ứng.

## Xuất Excel
Vào tab **Lịch sử**, lọc theo tháng, loại hoặc trạng thái, rồi bấm **Xuất Excel**. File có một dòng cho mỗi mặt hàng của mỗi phiếu, kèm người gửi, người duyệt, thời điểm và ghi chú.

## Sau này: kết nối Sapo
Khi Sapo cấp API key cho cửa hàng FnB, có thể thêm một Supabase Edge Function chạy định kỳ để kéo đơn hàng và tồn kho về. Key được lưu trong Supabase Secrets, không lưu trong repo này.

### Email thông báo phiếu (tự động)
- Phiếu mới → gửi chủ và quản lý (đã thêm email thật). Phiếu Hủy đơn POS có chữ **[Cần duyệt gấp]** ở tiêu đề.
- Phiếu được duyệt / từ chối → gửi người gửi phiếu (nếu họ đã thêm email).
- Gồm: Edge Function `supabase/functions/thong-bao` (tắt Verify JWT) + `supabase/003_thong_bao.sql` (trigger gọi hàm qua pg_net, lỗi gửi mail không bao giờ chặn việc lưu phiếu).
- Secrets của Edge Function: `SMTP_USER` = Gmail gửi (Gmail của chủ quán), `SMTP_PASS` = mật khẩu ứng dụng của Gmail đó (chủ quán tự dán, không đưa vào repo), `BAO_CAO_CC` = email phụ nhận bản sao mọi thông báo.

### Tồn kho tự tính (khi chưa nối Sapo)
- `supabase/004_ton_kho.sql`: thêm loại phiếu **XD Xuất dùng**, cột `hang.muc_toi_thieu`, view `ton_kho`.
- Tồn = số **Kiểm kê** đã duyệt gần nhất + **Nhập hàng** − **Hư hỏng** − **Xuất dùng** phát sinh sau đó. Chỉ tính phiếu đã duyệt.
- Trạng thái: Chưa nhập (chưa có phiếu nào), Hết hàng (tồn ≤ 0), Sắp hết (tồn ≤ mức tối thiểu), Còn hàng.
- Khi có Sapo: thay phiếu Xuất dùng bằng dữ liệu bán hàng từ API.

### Doanh thu, báo cáo cuối ngày, thông báo đẩy (`supabase/006_bao_cao.sql`)
- Tab **Doanh thu**: số liệu hôm nay, form **Chốt ca** (tiền mặt, chuyển khoản, khác, số đơn, đơn hủy), bảng theo dõi theo ngày, xuất Excel có công thức (Tổng, TB/đơn, tỷ lệ hủy, dòng cộng tháng).
  Nhân viên chốt và sửa ca mình trong ngày; chủ, quản lý xem và sửa mọi ngày; chỉ chủ xóa. Mọi lần sửa vào nhật ký.
- **Báo cáo cuối ngày 22:00** (kèm file Excel 3 sheet: doanh thu tháng có công thức, tồn kho, phiếu trong ngày; pg_cron `bao-cao-cuoi-ngay`, 15:00 UTC): email + thông báo đẩy tới chủ và quản lý: doanh thu, lũy kế tháng, hàng hết / sắp hết, phiếu trong ngày. Mỗi ngày tối đa 1 lần (`bao_cao_da_gui`).
- **Cảnh báo tồn kho**: duyệt phiếu Xuất dùng / Hư hỏng / Kiểm kê làm hàng hết hoặc sắp hết → email + thông báo đẩy ngay.
- **Thông báo đẩy**: app là PWA (`manifest.webmanifest`, `sw.js`). Mỗi máy bật một lần ở tab Tài khoản. iPhone/iPad: Safari → Chia sẻ → Thêm vào MH chính, mở từ biểu tượng rồi bật (iOS 16.4+).
  Khóa VAPID do Edge Function tự tạo lần đầu và giữ trong bảng `push_khoa` (chỉ service role đọc), không cần dán khóa nào.
- Tồn kho xuất Excel: cột Tồn = Kiểm kê + Nhập − Xuất và cột Trạng thái là công thức.

### 007 – Tách doanh thu theo kênh
Chạy `supabase/007_doanh_thu_kenh.sql` (chạy lại nhiều lần vẫn an toàn). Bảng `chot_ca` có 2 nhóm:
- **Bán tại quán**: `tien_mat`, `chuyen_khoan`, `tien_the`, `so_don_quan` → cột tự tính `tai_quan`.
- **App giao đồ ăn**: `grab`, `shopee`, `app_khac`, `so_don_app` → cột tự tính `app`.
- `tong = tai_quan + app`, `so_don = so_don_quan + so_don_app` (tự tính). Cột `khac` cũ được dồn vào `app_khac`.

### 008 – Báo cáo kho theo kỳ, hạn sử dụng, trả hàng NCC
Chạy `supabase/008_kho_ky.sql` (chạy lại nhiều lần vẫn an toàn), rồi deploy lại function `thong-bao`.
- Loại phiếu mới **TR – Trả hàng NCC** (trừ tồn, bắt buộc ghi lý do).
- Phiếu nhập ghi **hạn sử dụng** từng dòng (`dong[].hsd`). View `han_dung`: còn lại theo lô (nhập trước dùng trước), báo sắp hết hạn khi ≤ 3 ngày.
- `nxt(tu, den)`: nhập - xuất - tồn của kỳ bất kỳ. Tồn cuối = Tồn đầu + Nhập − Dùng − Hủy − Trả + Chênh kiểm kê.
- Lịch gửi (giờ Việt Nam): 22:00 mỗi ngày; **7:00 ngày 1** báo cáo trọn tháng trước (đúng 28/29/30/31 ngày); **7:00 ngày 1/1** báo cáo trọn năm trước. Mỗi kỳ chỉ gửi 1 lần (`bao_cao_ky_da_gui`).

### 009 – Mã vạch + nhập phiếu từ Excel
Chạy `supabase/009_ma_vach.sql`. Cột `hang.ma_vach text[]` (một mã chỉ thuộc một mặt hàng, kiểm tra bằng trigger).
- Quét bằng camera: `vendor/html5-qrcode.min.js` (html5-qrcode 2.3.9, Apache-2.0). Cần HTTPS (GitHub Pages có sẵn) và cho phép camera.
- Máy quét cầm tay (USB/Bluetooth, chế độ bàn phím) dùng được ở ô "Gõ mã hoặc tên hàng" và ô gõ mã trong cửa sổ quét.
- Gửi phiếu → "Nhập phiếu từ file Excel": tự nhận cột theo tên (có/không dấu), gom dòng theo Ngày + NCC + Số chứng từ thành từng phiếu, dòng lỗi bị bỏ qua, phiếu vẫn chờ duyệt.

## 010 – Phân quyền: chủ, quản lý, trưởng ca, nhân viên

Chạy `supabase/010_phan_quyen.sql` trong SQL Editor, rồi deploy Edge Function `tai-khoan`
(`supabase/functions/tai-khoan/index.ts`, **Verify JWT tắt**: hàm tự kiểm người gọi).

- Vai trò mới **Trưởng ca**. Mỗi trưởng ca / nhân viên có danh sách quyền tick riêng (`nguoi_dung.quyen`):
  gửi từng loại phiếu (NH, KK, XD, DH, HH, TR, HD, KH), `chot_ca`, `xem_dt`, `duyet`.
- **Quản lý** làm mọi việc như chủ nhưng không xóa được gì (phiếu, mặt hàng, chốt ca, tài khoản),
  và chỉ cấp quyền cho trưởng ca / nhân viên / chỉ xem.
- Trưởng ca có quyền `duyet` duyệt mọi phiếu, kể cả **Hủy đơn POS**, và khoản chi (từ `supabase/020`). Không ai tự duyệt của mình, trừ chủ.
- Loại phiếu mới **DH – Đặt hàng (order)**: ghi hàng cần đặt nhà cung cấp, không làm đổi tồn kho.
- Tab Nhân sự: chủ / quản lý tạo tài khoản (tên đăng nhập + mật khẩu ban đầu), đổi vai trò, tick quyền,
  đặt lại mật khẩu. Khóa tài khoản = chọn vai trò "Chờ cấp quyền / đã khóa".

### 011_cong_thuc.sql: món, công thức, số ly bán, hộp đã khui
- `hang` thêm `dv_dung` (đơn vị khi pha), `quy_doi` (1 đơn vị kho = ? đơn vị pha), `dung_sau_khui` (số ngày dùng sau khi khui).
- Bảng `mon`, `cong_thuc` (lượng cho 1 ly, theo đơn vị pha), `ban_mon` (số ly bán theo ngày, nhập khi chốt ca), `hop_khui` (hộp đang mở, hạn sau khui, số còn lại đo được).
- `kho_dong` cộng thêm dòng `BAN` = số ly × công thức, nên `ton_kho`, `nxt` tự trừ kho theo ly bán. Nên nhập số ly trước khi kiểm kê.
- App: tab Kho có các mục Hàng trong kho, Hộp đang mở, Hạn sử dụng, Nhập hàng theo tháng/năm, Hàng vào - ra. Tab Hàng và món có Món bán và công thức.

### 012_thu_chi.sql: lời lỗ từng món, công nợ nhà cung cấp, thu chi, đặt hàng 1 chạm
- Phiếu Nhập hàng ghi giá từng dòng (`dong[].don_gia`), số đã trả ngay (`phieu.da_tra`) và hạn trả (`phieu.han_tra`). `hang.gia_nhap` là giá tham khảo khi chưa có phiếu ghi giá.
- Bảng `thu_chi`: khoản thu, chi ngoài bán hàng. Trả tiền nhà cung cấp là khoản chi `nhom = 'tra_ncc'` có tên `ncc`.
- Tab Thu chi, lời lỗ: giá vốn và lời từng ly, công nợ từng nhà cung cấp (tiền trả sau trừ vào phiếu cũ nhất), lời ước tính theo tháng.
- Kho → Cần đặt hàng: tự lên danh sách hàng hết hoặc dưới mức báo, chia theo nhà cung cấp gần nhất; một chạm tạo phiếu Đặt hàng, xuất Excel hoặc chép tin nhắn Zalo.

### 013_ten_sapo.sql: nhập file báo cáo Sapo, nhập file kiểm kê
- Sapo không cung cấp API nên số bán lấy từ file. Doanh thu → Chốt ca → **Nhập file Sapo** đọc file Excel của Sapo FnB (Báo cáo mặt hàng, loại Mặt hàng bán chạy, 1 ngày) và điền số ly từng món. Bấm Lưu chốt ca mới ghi vào `ban_mon`.
- Bảng `ten_sapo` nhớ tên trên Sapo ứng với món nào (`mon_ma` null = không tính ly, vd topping). Khóa là tên + đơn vị đã bỏ dấu.
- Kho → **Kiểm kê**: tải file để đếm, nhập file đã đếm, xem chênh lệch rồi gửi phiếu KK chờ duyệt. Mỗi dòng phiếu KK lưu thêm `dong[].he_thong` (số máy đang ghi lúc gửi) để theo dõi thiếu, dư qua từng lần.

### 014_menu.sql: mục Menu (giá bán, món, công thức)
- Menu và giá bán: sửa giá ngay trong bảng, thêm món (mã tự đặt M001…), bật tắt món. Công thức món: lượng cho 1 ly, giá vốn tính ngay khi gõ.
- Một file Excel cho tất cả: trang `Menu`, `Cong thuc`, `Nguyen lieu` (quy đổi 1 chai = ? ml). Nhập file có bước xem trước. Món nào có một dòng công thức lỗi thì bỏ cả công thức món đó.
- Mọi lần lưu đi qua hàm `luu_menu` (một giao dịch, có lỗi thì không lưu gì).
- `gia_mon` và `cong_thuc_ls` nhớ giá và công thức theo ngày hiệu lực; `kho_dong` trừ kho theo công thức của ngày bán. Tick "Công thức cũ bị ghi sai" (`p_ca_cu`) thì tính lại cả ngày trước.
- Hàng đơn vị kg / lít tự có quy đổi 1000 g / 1000 ml.

### 015_don_dat.sql: đơn đặt hàng
- Đơn = phiếu `DH` có giá từng dòng (`dong[].don_gia`) và `tien`. Chủ quán đặt thì duyệt luôn, người khác đặt thì chờ duyệt. Ghi tay, nhập Excel, hoặc tạo từ Cần đặt hàng.
- Kho > Đơn đặt hàng: chờ giao, giao còn thiếu, đã nhận đủ, đã đóng. Bấm Nhận hàng, ghi số thực nhận, giá, hạn dùng rồi xác nhận.
- Hàm `nhan_hang` tạo phiếu `NH` nối với đơn (`phieu.don_id`, `dong[].k` = thứ tự dòng trong đơn). Chủ quán xác nhận thì vào kho ngay; người khác thì chờ duyệt. Hai người cùng nhận một đơn thì người sau bị chặn (`p_lan`).
- `don_dong`: đơn không chờ giao nữa. Phiếu nhập bị từ chối thì đơn mở lại.

### 016_don_mon.sql: chờ hay đóng từng món thiếu
- `don_bo` (đơn, dòng `k`): món không chờ giao nữa. Chọn khi nhận hàng (`nhan_hang(..., p_bo)`) hoặc bấm ở danh sách đơn. Chủ và quản lý mở lại được. Phiếu nhập bị từ chối thì món mở lại.
- `don_dong` vẫn dùng cho nút Đóng cả đơn.

### Nhập phiếu từ Excel: mẫu 02-VT và hàng mới
- Đọc được phiếu xuất kho 02-VT của nhà cung cấp (NCC, ngày, số phiếu ở đầu file; lấy cột Tổng đã gồm VAT). Tự chọn loại Đặt hàng.
- Hàng chưa có trong danh mục: chủ quán, quản lý thêm luôn ở bước xem trước (mã lấy theo file, không cần mã vạch).

### 017: chỉnh giờ gửi báo cáo
- Chạy `supabase/017_gio_bao_cao.sql` trong SQL Editor. Chủ quán, quản lý chỉnh ở tab Tài khoản > Giờ gửi báo cáo.
- Lịch 5 phút `bao-cao-theo-gio` thay 3 lịch giờ cố định. Báo cáo ngày chọn trong 05:00–23:45.

### Giao diện giống trang Chấm công
- Máy tính: menu bên trái theo nhóm, đầu trang cố định, chỉ phần nội dung cuộn. Điện thoại: đầu trang và menu đáy cố định, nút Thêm mở bảng ô vuông.

### Lịch sử thao tác (chỉ chủ quán)
- Chạy `supabase/018_lich_su_thao_tac.sql`. Ghi mọi thay đổi dữ liệu, đăng nhập, xuất Excel, đặt lại mật khẩu; chỉ vai trò chủ đọc được (RLS).

### Chức vụ (chủ quán tự đặt)
- Chạy `supabase/019_chuc_vu.sql`. Nhân sự > Cài đặt chức vụ: thêm, sửa, xóa. Mỗi chức vụ dựa trên một mức quyền sẵn có (quản lý, trưởng ca, nhân viên, chỉ xem); RLS vẫn dựa trên `nguoi_dung.vai_tro`.

### Duyệt khoản chi
- Chạy MỘT lần `supabase/020_duyet_huy_va_chi.sql` (đặt lại quyền mẫu Trưởng ca, Nhân viên). Khoản chi của trưởng ca, nhân viên ở trạng thái chờ duyệt, chưa tính vào chi phí. Deploy lại Edge Function `thong-bao` để trưởng ca nhận thông báo yêu cầu hủy đơn.

### Báo cáo từ sàn giao đồ ăn
- Chạy `supabase/021_bao_cao_san.sql`. Doanh thu > Thêm file báo cáo sàn: PDF báo cáo ngày của GrabFood được đọc tự động (`vendor/pdf.min.js`, pdf.js 3.11.174); file sàn khác thì gõ tay, chờ có mẫu. Chủ/quản lý nhập; số này chỉ để đối chiếu, không cộng vào chốt ca hay lời lỗ.

### Điện thoại
- Màn ≤760px dùng cỡ chữ, ô, nút nhỏ (khối CSS "Điện thoại gọn" cuối thẻ style).

### Nhận hàng: quét và kiểm từng món
- Chạy `supabase/023_kiem_nhan.sql`. Số đã kiểm (thực nhận, giá, HSD, NSX, số lô) lưu ở `don_tick.du_lieu`, chỉ cộng kho khi xác nhận.
- Mở một món có ô "Quét lưu mã vạch" (chủ, quản lý): quét một lần, lần sau nhận ra. Món không có mã thì bỏ qua.
- Thiếu hàng: ghi số thực nhận ít hơn hoặc bấm "Chưa giao món này"; "Chép tin báo thiếu" tạo tin gửi nhà cung cấp.
- Hai bước: kiểm từng món, rồi "Xem đối chiếu" (bảng Cần / Nhận / Lệch) và xác nhận. Danh sách đơn được ẩn trong lúc nhận.

### Số lô, ngày sản xuất, chi tiết món
- Phiếu Nhập hàng và màn Nhận hàng có ô Số lô, NSX (lưu trong `phieu.dong[].so_lo`, `.nsx`), để trống được.
- Bấm tên món ở Kho hoặc Hàng hóa để xem thông tin, lịch sử nhập (từ phiếu đã duyệt) và lịch sử dùng (`kho_dong` cho phần bán ra).

### Ô tích kiểm hàng
- Chạy `supabase/022_don_tick.sql`. Đơn đặt hàng có ô tích từng món để soát hàng trước khi bấm Nhận hàng; chỉ đánh dấu, không cộng kho. Món đã tích được điền sẵn đủ số ở màn Nhận hàng; nhận xong thì xoá ô tích của đơn đó.

### Sao lưu, đếm kho trên app, nhà cung cấp
- Tài khoản → Sao lưu: tải toàn bộ dữ liệu ra Excel hoặc JSON (chủ, quản lý). App chưa có nút khôi phục.
- Kho → Kiểm kê → "Đếm ngay trên app": số đang đếm lưu trên máy, gửi duyệt thì mới đổi kho.
- Kho → Nhà cung cấp: chạy `supabase/024_ncc.sql`.
- Email cuối ngày có mục nợ nhà cung cấp quá hạn / tới hạn: deploy lại hàm `thong-bao`.

### Theo dõi kho và doanh thu
- Chốt ca có đếm tiền trong két (chạy `supabase/025_tien_mat.sql`).
- Mỗi ngày 2 ca (chạy `supabase/026_hai_ca.sql`): mỗi ca lưu ở `chot_ca_ca`, hệ thống tự cộng vào `chot_ca`. Số ly nhập một lần ở ca 2.
- Menu có 2 giá: tại quán (`gia`) và AppFood (`gia_app`, chạy `supabase/027_gia_app.sql`). Lời lỗ và món bán chạy tính theo giá tại quán.
- Bao bì mỗi ly (`supabase/028_bao_bi.sql`): món có cỡ M/L/XL; bảng `bao_bi` ghi ly, nắp/màng, tem, ống hút, muỗng, túi cho từng cỡ. Được cộng vào giá vốn và trừ kho theo số ly bán, riêng với công thức. Sửa ở Menu → Bao bì mỗi ly.
- Lời ước tính trừ phí sàn = khách trả − thực nhận trong báo cáo sàn; chốt ca cần ghi tiền khách trả.
- Doanh thu: bảng cả năm, món bán chạy. Kho: giá trị tồn, còn đủ dùng mấy ngày (trung bình tối đa 14 ngày). Thu chi: tab Hao hụt.

### 029_sua_don.sql: sửa đơn đặt hàng, lịch sử đơn

- Đơn đang chờ giao sửa được số lượng, giá, thêm món, huỷ món (bắt buộc ghi lý do) qua rpc `sua_don`. Chủ quán sửa mọi đơn; leader/quản lý có quyền duyệt sửa đơn của người khác.
- Bảng `don_su_kien` giữ lịch sử sửa, huỷ món, đóng, mở lại. Kho → Đơn đặt hàng → "Lịch sử đơn" hoặc lọc "Lịch sử đặt hàng".

### 030_quy_cach.sql: kiểm kê cuối ngày

- Menu "Kiểm cuối ngày" (hoặc Kho → Kiểm kê): tồn đầu lấy từ lần đếm trước, ghi hàng nguyên + hàng lẻ, cho mượn, huỷ; app tính số đã dùng và gửi thành phiếu kiểm kê.
- Đếm lại: người duyệt bấm "Trả lại để đếm lại món lệch" trên phiếu kiểm chờ duyệt, tích món; nhân viên chỉ đếm lại các món đó, phiếu mới giữ nguyên số các món còn lại (không cần chạy thêm SQL).
- `hang.quy_cach`: 1 hàng nguyên bằng bao nhiêu đơn vị (chủ/quản lý sửa ngay trên bảng; chưa ghi thì đoán theo tên hàng).
- File kiểm kê đúng bảng đào tạo của quán (STT, nhóm, tên, ĐVT, quy cách, tồn đầu, nhập, xuất, huỷ, tồn cuối nguyên/lẻ): Kho → Kiểm kê → "Tải file để đếm" (ghi tồn cuối rồi "Nhập file đã đếm") và "Xuất Excel lần này" (người duyệt, thêm đã dùng, máy ghi, chênh lệch). Định dạng ô và khổ in A4 ngang dùng vendor/xlsx-style.min.js.
