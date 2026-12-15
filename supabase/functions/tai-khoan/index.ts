// Edge Function tai-khoan: chủ quán / quản lý tạo tài khoản nhân viên và đặt lại mật khẩu cho họ.
// Deploy với "Verify JWT" TẮT: hàm tự kiểm tra người gọi bằng access token của họ.
// Body:
//   { hanh_dong: "tao", ten, ten_dang_nhap, mat_khau, vai_tro, quyen: string[] }
//   { hanh_dong: "mat_khau", id, mat_khau }
import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const MIEN = "@tuctactea.app";
const QUYEN = ["NH", "XD", "KK", "HH", "HD", "TR", "DH", "KH", "chot_ca", "xem_dt", "duyet"];
// Vai trò mà người gọi được tạo / quản lý
const DUOC: Record<string, string[]> = {
  chu: ["quan_ly", "truong_ca", "nhan_vien", "xem"],
  quan_ly: ["truong_ca", "nhan_vien", "xem"],
};
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const tra = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const loi = (m: string, status = 400) => tra({ loi: m }, status);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return loi("Chỉ nhận POST", 405);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: u, error: ue } = await db.auth.getUser(token);
  if (ue || !u?.user) return loi("Chưa đăng nhập", 401);
  const { data: toi } = await db.from("nguoi_dung").select("vai_tro").eq("id", u.user.id).maybeSingle();
  const duoc = DUOC[toi?.vai_tro ?? ""];
  if (!duoc) return loi("Chỉ chủ quán hoặc quản lý được làm việc này", 403);

  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return loi("Dữ liệu không hợp lệ"); }
  const matKhau = String(b.mat_khau ?? "");
  if (matKhau.length < 6) return loi("Mật khẩu tối thiểu 6 ký tự");

  if (b.hanh_dong === "tao") {
    const tdn = String(b.ten_dang_nhap ?? "").trim().toLowerCase();
    if (!/^[a-z0-9._-]{3,30}$/.test(tdn)) return loi("Tên đăng nhập 3–30 ký tự: chữ không dấu, số, dấu chấm, gạch ngang hoặc gạch dưới");
    const vaiTro = String(b.vai_tro ?? "");
    if (!duoc.includes(vaiTro)) return loi("Bạn không được tạo tài khoản với vai trò này", 403);
    const ten = String(b.ten ?? "").trim().slice(0, 80) || tdn;
    const quyen = Array.isArray(b.quyen) ? [...new Set(b.quyen.map(String).filter((q) => QUYEN.includes(q)))] : [];

    const { data: trung } = await db.from("nguoi_dung").select("id").eq("ten_dang_nhap", tdn).maybeSingle();
    if (trung) return loi("Tên đăng nhập này đã có người dùng");
    const { data: tao, error: te } = await db.auth.admin.createUser({
      email: tdn + MIEN, password: matKhau, email_confirm: true, user_metadata: { ten },
    });
    if (te || !tao?.user) {
      return loi(/already|registered|exists/i.test(te?.message ?? "") ? "Tên đăng nhập này đã có người dùng" : "Không tạo được: " + (te?.message ?? ""));
    }
    // Hồ sơ nguoi_dung do trigger tạo (vai trò 'moi'); cấp vai trò + quyền ngay
    const { error: se } = await db.from("nguoi_dung")
      .update({ vai_tro: vaiTro, quyen: ["truong_ca", "nhan_vien"].includes(vaiTro) ? quyen : [], ten })
      .eq("id", tao.user.id);
    if (se) return loi("Đã tạo đăng nhập nhưng chưa cấp được quyền: " + se.message, 500);
    return tra({ ok: true, id: tao.user.id, ten_dang_nhap: tdn });
  }

  if (b.hanh_dong === "mat_khau") {
    const id = String(b.id ?? "");
    if (id === u.user.id) return loi("Đổi mật khẩu của chính mình ở tab Tài khoản");
    const { data: ai } = await db.from("nguoi_dung").select("vai_tro").eq("id", id).maybeSingle();
    if (!ai) return loi("Không tìm thấy tài khoản", 404);
    if (![...duoc, "moi"].includes(ai.vai_tro)) return loi("Bạn không được đặt mật khẩu cho tài khoản này", 403);
    const { error } = await db.auth.admin.updateUserById(id, { password: matKhau });
    if (error) return loi("Không đặt được mật khẩu: " + error.message, 500);
    return tra({ ok: true });
  }

  return loi("hanh_dong không hợp lệ");
});
