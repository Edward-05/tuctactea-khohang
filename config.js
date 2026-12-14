// Điền 2 giá trị lấy từ Supabase > Project Settings > API (hoặc Connect).
// "anon public" key được phép để công khai: dữ liệu vẫn được khóa bằng phân quyền trong cơ sở dữ liệu.
// TUYỆT ĐỐI không dán "service_role" / "secret" key vào đây.
window.CAU_HINH = {
  url: "",      // vd: https://abcdxyz.supabase.co
  anonKey: ""   // chuỗi dài bắt đầu bằng eyJ... hoặc sb_publishable_...
};
