// Gửi email thông báo phiếu kho qua Gmail SMTP (cổng 465).
// Gọi từ trigger Postgres (supabase/003_thong_bao.sql) với body {"id": "<phieu id>"}.
// Hàm tự đọc phiếu từ CSDL, nên body giả mạo không đổi được nội dung thư;
// bảng thong_bao_da_gui chặn gửi lặp cùng một sự kiện.
// Secrets cần đặt (Edge Functions → Secrets): SMTP_USER, SMTP_PASS.
// Tùy chọn: BAO_CAO_CC (email phụ nhận bản sao mọi thông báo, cách nhau dấu phẩy), APP_URL.
import nodemailer from "npm:nodemailer@6.9.16";
import { createClient } from "npm:@supabase/supabase-js@2";

const LOAI: Record<string, string> = { NH: "Nhập hàng", XD: "Xuất dùng", KK: "Kiểm kê", HH: "Hư hỏng / hủy hàng", HD: "Hủy đơn POS", KH: "Khác" };
const MAU: Record<string, string> = { NH: "#1d6fd6", KK: "#7a3db8", HH: "#e0701b", HD: "#d32f2f", KH: "#6b7480", XD: "#0e7c86" };
const NOI_BO = "@tuctactea.app";
const CC = (Deno.env.get("BAO_CAO_CC") ?? "").split(",").map((x) => x.trim()).filter(Boolean);
const APP = Deno.env.get("APP_URL") ?? "https://edward-05.github.io/tuctactea-khohang/";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const mail = nodemailer.createTransport({
  host: "smtp.gmail.com", port: 465, secure: true,
  auth: { user: Deno.env.get("SMTP_USER"), pass: Deno.env.get("SMTP_PASS") },
});

const esc = (s: unknown) => String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
const tien = (n: number) => n ? new Intl.NumberFormat("vi-VN").format(n) + " ₫" : "";
const thatEmail = (e?: string | null) => !!e && !e.endsWith(NOI_BO);

function noiDung(p: any, nguoiGui: string, tieuDe: string, dong2: string) {
  const mau = MAU[p.loai] ?? "#6b7480";
  const hang = p.loai === "HD"
    ? `<p>Mã đơn Sapo: <b>${esc(p.ma_don)}</b> ${esc(tien(p.tien))}</p>`
    : `<table style="border-collapse:collapse;width:100%;font-size:14px">${(p.dong ?? []).map((d: any) =>
        `<tr><td style="border-bottom:1px solid #e3e7eb;padding:4px 6px">${esc(d.ma)}</td><td style="border-bottom:1px solid #e3e7eb;padding:4px 6px">${esc(d.ten)}</td><td style="border-bottom:1px solid #e3e7eb;padding:4px 6px;text-align:right">${esc(d.sl)} ${esc(d.dvt)}</td></tr>`).join("")}</table>`;
  return `<div style="font-family:Arial,sans-serif;color:#1f2933;max-width:560px">
<div style="border-left:5px solid ${mau};padding:4px 12px;margin-bottom:12px"><b style="color:${mau}">${esc(LOAI[p.loai] ?? p.loai)}</b> · ${esc(p.so)}</div>
<h2 style="margin:0 0 8px;font-size:18px">${esc(tieuDe)}</h2>
<p style="margin:0 0 12px">${dong2}</p>
<p style="margin:0 0 4px;color:#6b7480;font-size:13px">Ngày ${esc(p.ngay)} · Người gửi: ${esc(nguoiGui)}${p.ncc ? " · NCC: " + esc(p.ncc) : ""}</p>
${hang}
${p.ghi_chu ? `<p><b>Ghi chú:</b> ${esc(p.ghi_chu)}</p>` : ""}
<p style="margin-top:16px"><a href="${APP}#duyet" style="background:#0b5d4b;color:#fff;padding:9px 16px;text-decoration:none;border-radius:3px">Mở app</a></p>
</div>`;
}

Deno.serve(async (req) => {
  try {
    const { id } = await req.json();
    const { data: p } = await db.from("phieu").select("*").eq("id", id).maybeSingle();
    if (!p) return new Response("khong co phieu", { status: 404 });
    const { data: nd } = await db.from("nguoi_dung").select("id,ten,ten_dang_nhap,email,vai_tro");
    const ten = (uid: string) => { const u = nd?.find((x) => x.id === uid); return u?.ten || u?.ten_dang_nhap || "—"; };

    const suKien = p.trang_thai === "cho" ? "moi" : `${p.trang_thai}:${p.duyet_luc}`;
    const { error: dup } = await db.from("thong_bao_da_gui").insert({ phieu_id: p.id, su_kien: suKien });
    if (dup) return new Response("da gui", { status: 200 });

    let to: string[] = [], subject = "", html = "";
    if (suKien === "moi") {
      to = (nd ?? []).filter((u) => ["chu", "quan_ly"].includes(u.vai_tro) && u.id !== p.nguoi_gui && thatEmail(u.email)).map((u) => u.email!);
      const gap = p.loai === "HD" ? "[Cần duyệt gấp] " : "";
      subject = `${gap}${LOAI[p.loai] ?? p.loai} ${p.so} chờ duyệt – ${ten(p.nguoi_gui)}`;
      html = noiDung(p, ten(p.nguoi_gui), "Có phiếu mới chờ duyệt", "Vào app, tab <b>Chờ duyệt</b> để duyệt hoặc từ chối.");
    } else {
      const g = nd?.find((u) => u.id === p.nguoi_gui);
      if (thatEmail(g?.email)) to = [g!.email!];
      const ok = p.trang_thai === "ok";
      subject = `${LOAI[p.loai] ?? p.loai} ${p.so} ${ok ? "đã được duyệt" : "bị từ chối"}`;
      html = noiDung(p, ten(p.nguoi_gui), ok ? "Phiếu đã được duyệt" : "Phiếu bị từ chối",
        `Người duyệt: <b>${esc(ten(p.nguoi_duyet))}</b>${p.ghi_chu_duyet ? ` · Lý do: ${esc(p.ghi_chu_duyet)}` : ""}`);
    }
    const cc = CC.filter((x) => !to.includes(x));
    if (!to.length && !cc.length) return new Response("khong co nguoi nhan", { status: 200 });
    await mail.sendMail({ from: `"Túc Tắc Tea" <${Deno.env.get("SMTP_USER")}>`, to: to.length ? to : cc, cc: to.length ? cc : undefined, subject, html });
    return new Response("ok", { status: 200 });
  } catch (e) {
    console.error(e);
    return new Response(String(e), { status: 500 });
  }
});
