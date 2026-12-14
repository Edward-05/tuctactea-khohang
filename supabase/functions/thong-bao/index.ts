// Thông báo của app phiếu kho Túc Tắc Tea: email (Gmail SMTP cổng 465) + thông báo đẩy (Web Push).
// Ba cách gọi (tắt "Verify JWT"; nội dung luôn đọc lại từ CSDL nên body giả mạo không đổi được thư):
//   {"id": "<phieu id>"}     trigger 003 gọi khi có phiếu mới / phiếu được duyệt hoặc từ chối.
//                             Phiếu được duyệt mà làm hàng hết / sắp hết → cảnh báo tồn kho.
//   {"bao_cao": "ngay"}       pg_cron gọi lúc 22:00 (006). Mỗi ngày gửi tối đa 1 lần.
//   {"khoa": 1}               app lấy khóa công khai để bật thông báo đẩy (tự tạo khóa lần đầu).
// Secrets: SMTP_USER, SMTP_PASS. Tùy chọn: BAO_CAO_CC (email phụ, cách nhau dấu phẩy), APP_URL.
import nodemailer from "npm:nodemailer@6.9.16";
import { createClient } from "npm:@supabase/supabase-js@2";
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import * as XLSX from "npm:xlsx@0.18.5";

const LOAI: Record<string, string> = { NH: "Nhập hàng", XD: "Xuất dùng", KK: "Kiểm kê", HH: "Hư hỏng / hủy hàng", HD: "Hủy đơn POS", KH: "Khác" };
const MAU: Record<string, string> = { NH: "#1d6fd6", KK: "#7a3db8", HH: "#e0701b", HD: "#d32f2f", KH: "#6b7480", XD: "#0e7c86" };
const NOI_BO = "@tuctactea.app";
const CC = (Deno.env.get("BAO_CAO_CC") ?? "").split(",").map((x) => x.trim()).filter(Boolean);
const APP = Deno.env.get("APP_URL") ?? "https://edward-05.github.io/tuctactea-khohang/";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, authorization, apikey, x-client-info" };

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const mail = nodemailer.createTransport({
  host: "smtp.gmail.com", port: 465, secure: true,
  auth: { user: Deno.env.get("SMTP_USER"), pass: Deno.env.get("SMTP_PASS") },
});

const esc = (s: unknown) => String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
const tien = (n: unknown) => new Intl.NumberFormat("vi-VN").format(Number(n) || 0) + " ₫";
const so = (n: unknown) => new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 3 }).format(Number(n) || 0);
const thatEmail = (e?: string | null) => !!e && !e.endsWith(NOI_BO);
const homNay = () => new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);   // ngày giờ Việt Nam
const vnNgay = (s: string) => s ? `${s.slice(8, 10)}/${s.slice(5, 7)}/${s.slice(0, 4)}` : "";
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });

type ND = { id: string; ten: string | null; ten_dang_nhap: string | null; email: string | null; vai_tro: string };
async function nguoiDung(): Promise<ND[]> {
  const { data, error } = await db.from("nguoi_dung").select("id,ten,ten_dang_nhap,email,vai_tro");
  if (error) throw error;
  return data ?? [];
}
const quanLy = (nd: ND[]) => nd.filter((u) => ["chu", "quan_ly"].includes(u.vai_tro));

async function guiMail(to: string[], subject: string, html: string, attachments?: { filename: string; content: Uint8Array }[]) {
  to = [...new Set(to.filter(thatEmail))];
  const cc = CC.filter((x) => !to.includes(x));
  if (!to.length && !cc.length) return false;
  await mail.sendMail({ from: `"Túc Tắc Tea" <${Deno.env.get("SMTP_USER")}>`, to: to.length ? to : cc, cc: to.length && cc.length ? cc : undefined, subject, html, attachments });
  return true;
}

/* ---------- Web Push ---------- */
let appServer: webpush.ApplicationServer | null = null;
async function khoaPush(): Promise<{ cong: string; rieng: webpush.ExportedVapidKeys }> {
  const { data } = await db.from("push_khoa").select("cong,rieng").eq("id", 1).maybeSingle();
  if (data) return data as any;
  const keys = await webpush.generateVapidKeys({ extractable: true });
  const moi = { id: 1, cong: await webpush.exportApplicationServerKey(keys), rieng: await webpush.exportVapidKeys(keys) };
  const { error } = await db.from("push_khoa").insert(moi);
  if (error) {   // hai lần gọi cùng lúc: lấy khóa đã lưu
    const { data: d2 } = await db.from("push_khoa").select("cong,rieng").eq("id", 1).single();
    return d2 as any;
  }
  return moi;
}
async function server() {
  if (!appServer) {
    const k = await khoaPush();
    appServer = await webpush.ApplicationServer.new({ contactInformation: APP, vapidKeys: await webpush.importVapidKeys(k.rieng) });
  }
  return appServer;
}
async function guiPush(nguoi: string[], tin: { title: string; body: string; url?: string; tag?: string }) {
  nguoi = [...new Set(nguoi)];
  if (!nguoi.length) return 0;
  const { data: subs } = await db.from("push_sub").select("endpoint,p256dh,auth").in("nguoi", nguoi);
  if (!subs?.length) return 0;
  const s = await server();
  const payload = JSON.stringify({ ...tin, url: tin.url ?? APP });
  let n = 0;
  await Promise.all(subs.map(async (x) => {
    try {
      await s.subscribe({ endpoint: x.endpoint, keys: { p256dh: x.p256dh, auth: x.auth } })
        .pushTextMessage(payload, { urgency: webpush.Urgency.High, ttl: 86400 });
      n++;
    } catch (e) {
      const st = (e as any)?.response?.status;
      if (st === 404 || st === 410) await db.from("push_sub").delete().eq("endpoint", x.endpoint);
      else console.error("push", st, String(e));
    }
  }));
  return n;
}

/* ---------- Thư phiếu ---------- */
function khungThu(mau: string, nhan: string, tieuDe: string, than: string, nut = "#duyet") {
  return `<div style="font-family:Arial,sans-serif;color:#1f2933;max-width:620px">
<div style="border-left:5px solid ${mau};padding:4px 12px;margin-bottom:12px"><b style="color:${mau}">${nhan}</b></div>
<h2 style="margin:0 0 10px;font-size:18px">${esc(tieuDe)}</h2>${than}
<p style="margin-top:18px"><a href="${APP}${nut}" style="background:#0b5d4b;color:#fff;padding:9px 16px;text-decoration:none;border-radius:3px">Mở app</a></p></div>`;
}
const td = "border-bottom:1px solid #e3e7eb;padding:5px 8px";
function bang(dau: string[], dong: string[][], phai: number[] = []) {
  return `<table style="border-collapse:collapse;width:100%;font-size:14px"><tr>${dau.map((h, i) => `<th style="${td};background:#eef1f4;text-align:${phai.includes(i) ? "right" : "left"};font-size:12px;color:#5f6b7a">${h}</th>`).join("")}</tr>${dong.map((r) => `<tr>${r.map((c, i) => `<td style="${td};text-align:${phai.includes(i) ? "right" : "left"}">${c}</td>`).join("")}</tr>`).join("")}</table>`;
}
function noiDungPhieu(p: any, nguoiGui: string, tieuDe: string, dong2: string) {
  const hang = p.loai === "HD"
    ? `<p>Mã đơn Sapo: <b>${esc(p.ma_don)}</b> ${p.tien ? esc(tien(p.tien)) : ""}</p>`
    : bang(["Mã", "Hàng", "SL"], (p.dong ?? []).map((d: any) => [esc(d.ma), esc(d.ten), `${esc(d.sl)} ${esc(d.dvt)}`]), [2]);
  return khungThu(MAU[p.loai] ?? "#6b7480", `${esc(LOAI[p.loai] ?? p.loai)} · ${esc(p.so)}`, tieuDe,
    `<p style="margin:0 0 12px">${dong2}</p><p style="margin:0 0 4px;color:#6b7480;font-size:13px">Ngày ${esc(vnNgay(p.ngay))} · Người gửi: ${esc(nguoiGui)}${p.ncc ? " · NCC: " + esc(p.ncc) : ""}</p>${hang}${p.ghi_chu ? `<p><b>Ghi chú:</b> ${esc(p.ghi_chu)}</p>` : ""}`);
}

async function xuLyPhieu(id: string) {
  const { data: p, error } = await db.from("phieu").select("*").eq("id", id).maybeSingle();
  if (error) throw error;
  if (!p) return json({ loi: "khong co phieu" }, 404);
  const nd = await nguoiDung();
  const ten = (uid: string) => { const u = nd.find((x) => x.id === uid); return u?.ten || u?.ten_dang_nhap || "—"; };

  const suKien = p.trang_thai === "cho" ? "moi" : `${p.trang_thai}:${p.duyet_luc}`;
  const { error: dup } = await db.from("thong_bao_da_gui").insert({ phieu_id: p.id, su_kien: suKien });
  if (dup) return json({ ok: "da gui" });

  const kq: Record<string, unknown> = {};
  if (suKien === "moi") {
    const nhan = quanLy(nd).filter((u) => u.id !== p.nguoi_gui);
    const gap = p.loai === "HD" ? "[Cần duyệt gấp] " : "";
    const subject = `${gap}${LOAI[p.loai] ?? p.loai} ${p.so} chờ duyệt – ${ten(p.nguoi_gui)}`;
    kq.mail = await guiMail(nhan.map((u) => u.email!), subject,
      noiDungPhieu(p, ten(p.nguoi_gui), "Có phiếu mới chờ duyệt", "Vào app, tab <b>Chờ duyệt</b> để duyệt hoặc từ chối."));
    kq.push = await guiPush(nhan.map((u) => u.id), { title: `${gap}Phiếu chờ duyệt: ${LOAI[p.loai] ?? p.loai}`, body: `${p.so} · ${ten(p.nguoi_gui)} gửi`, url: APP + "#duyet", tag: "phieu-" + p.id });
  } else {
    const ok = p.trang_thai === "ok";
    const g = nd.find((u) => u.id === p.nguoi_gui);
    kq.mail = await guiMail(g?.email ? [g.email] : [], `${LOAI[p.loai] ?? p.loai} ${p.so} ${ok ? "đã được duyệt" : "bị từ chối"}`,
      noiDungPhieu(p, ten(p.nguoi_gui), ok ? "Phiếu đã được duyệt" : "Phiếu bị từ chối",
        `Người duyệt: <b>${esc(ten(p.nguoi_duyet))}</b>${p.ghi_chu_duyet ? ` · Lý do: ${esc(p.ghi_chu_duyet)}` : ""}`));
    if (p.nguoi_gui !== p.nguoi_duyet) {
      kq.push = await guiPush([p.nguoi_gui], { title: `Phiếu ${ok ? "đã duyệt" : "bị từ chối"}`, body: `${p.so}${p.ghi_chu_duyet ? " · " + p.ghi_chu_duyet : ""}`, url: APP + "#gui", tag: "phieu-" + p.id });
    }
    // Duyệt phiếu làm giảm / chốt tồn → kiểm tra hàng hết, sắp hết
    if (ok && ["HH", "XD", "KK"].includes(p.loai)) kq.canh_bao = await canhBaoTon(p, nd);
  }
  return json(kq);
}

async function canhBaoTon(p: any, nd: ND[]) {
  const ma = [...new Set((p.dong ?? []).map((d: any) => String(d.ma ?? "").trim().toUpperCase()).filter(Boolean))];
  if (!ma.length) return 0;
  const { data, error } = await db.from("ton_kho").select("ma,ten,nhom,dvt,ton,muc_toi_thieu,trang_thai").in("ma", ma).in("trang_thai", ["het", "sap_het"]);
  if (error) throw error;
  if (!data?.length) return 0;
  const het = data.filter((r) => r.trang_thai === "het"), sap = data.filter((r) => r.trang_thai === "sap_het");
  const ql = quanLy(nd);
  const tieuDe = het.length ? `Hết hàng: ${het.map((r) => r.ten).slice(0, 3).join(", ")}${het.length > 3 ? "…" : ""}` : `Sắp hết: ${sap.map((r) => r.ten).slice(0, 3).join(", ")}${sap.length > 3 ? "…" : ""}`;
  const than = bang(["Mã", "Hàng", "Tồn", "Tối thiểu", "Trạng thái"], data.map((r) => [esc(r.ma), esc(r.ten), `${so(r.ton)} ${esc(r.dvt ?? "")}`, r.muc_toi_thieu == null ? "" : so(r.muc_toi_thieu),
    r.trang_thai === "het" ? `<b style="color:#d32f2f">Hết hàng</b>` : `<b style="color:#b26a00">Sắp hết</b>`]), [2, 3]);
  await guiMail(ql.map((u) => u.email!), `[Tồn kho] ${tieuDe}`,
    khungThu(het.length ? "#d32f2f" : "#b26a00", "Cảnh báo tồn kho", tieuDe, `<p style="margin:0 0 10px">Sau khi duyệt phiếu ${esc(p.so)} (${esc(LOAI[p.loai] ?? p.loai)}):</p>${than}`, "#ton-kho"));
  await guiPush(ql.map((u) => u.id), { title: het.length ? "⚠ Hết hàng" : "Sắp hết hàng", body: data.map((r) => `${r.ten}: ${so(r.ton)} ${r.dvt ?? ""}`).join(" · ").slice(0, 180), url: APP + "#ton-kho", tag: "ton-" + p.id });
  return data.length;
}

/* ---------- Báo cáo cuối ngày ---------- */
async function baoCaoNgay() {
  const ngay = homNay();
  const { error: dup } = await db.from("bao_cao_da_gui").insert({ ngay });
  if (dup) return json({ ok: "da gui" });
  const thang = ngay.slice(0, 7);
  const [nd, tk, ph, cc] = await Promise.all([
    nguoiDung(),
    db.from("ton_kho").select("*").order("nhom").order("ma"),
    db.from("phieu").select("*").eq("ngay", ngay).order("gui_luc"),
    db.from("chot_ca").select("*").gte("ngay", thang + "-01").lte("ngay", ngay).order("ngay"),
  ]);
  for (const r of [tk, ph, cc]) if (r.error) throw r.error;
  const ca = (cc.data ?? []).find((r) => r.ngay === ngay);
  const sumT = (k: string) => (cc.data ?? []).reduce((s, r) => s + Number(r[k] ?? 0), 0);
  const thangTong = sumT("tong"), thangDon = sumT("so_don"), thangQuan = sumT("tai_quan"), thangApp = sumT("app");
  const phieu = ph.data ?? [];
  const dem = (f: (p: any) => boolean) => phieu.filter(f).length;
  const het = (tk.data ?? []).filter((r) => r.trang_thai === "het"), sap = (tk.data ?? []).filter((r) => r.trang_thai === "sap_het");
  const ten = (uid: string) => { const u = nd.find((x) => x.id === uid); return u?.ten || u?.ten_dang_nhap || ""; };
  const file = fileExcel(ngay, cc.data ?? [], tk.data ?? [], phieu, ten);

  const pt = (x: number, t: number) => t ? Math.round(100 * x / t) + "%" : "–";
  const dt = ca
    ? bang(["Kênh", "Khoản", "Số tiền", "Số đơn"], [
        [`<b style="color:#1e7a46">Bán tại quán</b>`, "Tiền mặt", tien(ca.tien_mat), ""], ["", "Chuyển khoản / QR", tien(ca.chuyen_khoan), ""], ["", "Thẻ", tien(ca.tien_the), ""],
        ["", `<b style="color:#1e7a46">Tổng tại quán (${pt(ca.tai_quan, ca.tong)})</b>`, `<b style="color:#1e7a46">${tien(ca.tai_quan)}</b>`, so(ca.so_don_quan)],
        [`<b style="color:#c2410c">App giao đồ ăn</b>`, "GrabFood", tien(ca.grab), ""], ["", "ShopeeFood", tien(ca.shopee), ""], ["", "App khác", tien(ca.app_khac), ""],
        ["", `<b style="color:#c2410c">Tổng app (${pt(ca.app, ca.tong)})</b>`, `<b style="color:#c2410c">${tien(ca.app)}</b>`, so(ca.so_don_app)],
        ["<b>TỔNG NGÀY</b>", "", `<b>${tien(ca.tong)}</b>`, `<b>${so(ca.so_don)}</b>`],
        ["", "Trung bình / đơn", ca.so_don ? tien(Math.round(ca.tong / ca.so_don)) : "–", ""],
        ["", "Đơn hủy", tien(ca.tien_huy), so(ca.so_don_huy)]], [2, 3]) + (ca.ghi_chu ? `<p><b>Ghi chú ca:</b> ${esc(ca.ghi_chu)}</p>` : "")
    : `<p style="color:#d32f2f"><b>Chưa chốt ca hôm nay.</b> Vào app, tab Doanh thu để nhập.</p>`;
  const tonHtml = het.length + sap.length
    ? bang(["Mã", "Hàng", "Tồn", "Tối thiểu", "Trạng thái"], [...het, ...sap].map((r) => [esc(r.ma), esc(r.ten), `${so(r.ton)} ${esc(r.dvt ?? "")}`, r.muc_toi_thieu == null ? "" : so(r.muc_toi_thieu),
        r.trang_thai === "het" ? `<b style="color:#d32f2f">Hết hàng</b>` : `<b style="color:#b26a00">Sắp hết</b>`]), [2, 3])
    : `<p style="color:#1e8e3e">Không có mặt hàng hết hoặc sắp hết.</p>`;
  const phHtml = bang(["Loại phiếu", "Đã duyệt", "Chờ duyệt", "Từ chối"],
    Object.keys(LOAI).filter((k) => dem((p) => p.loai === k)).map((k) => [esc(LOAI[k]), so(dem((p) => p.loai === k && p.trang_thai === "ok")), so(dem((p) => p.loai === k && p.trang_thai === "cho")), so(dem((p) => p.loai === k && p.trang_thai === "tuchoi"))]), [1, 2, 3]);
  const html = khungThu("#0b5d4b", "Báo cáo cuối ngày", `Ngày ${vnNgay(ngay)}`,
    `<h3 style="font-size:15px;margin:16px 0 6px">1. Doanh thu</h3>${dt}
<p style="color:#5f6b7a;font-size:13px">Lũy kế tháng ${thang.slice(5)}/${thang.slice(0, 4)}: <b>${tien(thangTong)}</b> (tại quán ${tien(thangQuan)} · app ${tien(thangApp)}) · ${so(thangDon)} đơn · ${(cc.data ?? []).length} ngày đã chốt ca.</p>
<h3 style="font-size:15px;margin:16px 0 6px">2. Tồn kho cần chú ý (${het.length} hết, ${sap.length} sắp hết)</h3>${tonHtml}
<h3 style="font-size:15px;margin:16px 0 6px">3. Phiếu kho trong ngày (${phieu.length})</h3>${phieu.length ? phHtml : `<p style="color:#5f6b7a">Không có phiếu nào.</p>`}
<p style="color:#5f6b7a;font-size:13px;margin-top:14px">File Excel đính kèm có 3 sheet: Doanh thu tháng (có công thức), Tồn kho toàn bộ, Phiếu trong ngày.</p>`, "#doanh-thu");
  const ql = quanLy(nd);
  const sent = await guiMail(ql.map((u) => u.email!), `Báo cáo cuối ngày ${vnNgay(ngay)}: ${ca ? tien(ca.tong) + " · " + so(ca.so_don) + " đơn" : "chưa chốt ca"} · ${het.length} hết hàng`, html,
    [{ filename: `TucTacTea_BaoCao_${ngay}.xlsx`, content: file }]);
  const push = await guiPush(ql.map((u) => u.id), {
    title: `Báo cáo ${vnNgay(ngay)}`,
    body: `${ca ? "Doanh thu " + tien(ca.tong) + " (quán " + tien(ca.tai_quan) + ", app " + tien(ca.app) + ") · " + so(ca.so_don) + " đơn" : "Chưa chốt ca"} · ${het.length} hết, ${sap.length} sắp hết`,
    url: APP + "#doanh-thu", tag: "bao-cao-" + ngay,
  });
  return json({ ngay, mail: sent, push });
}

/* File Excel đính kèm báo cáo: công thức để kế toán đối chiếu, sửa số là tự tính lại. */
const THU = ["CN", "T2", "T3", "T4", "T5", "T6", "T7"];
const STP: Record<string, string> = { cho: "Chờ duyệt", ok: "Đã duyệt", tuchoi: "Từ chối" };
const ngayX = (s: string) => new Date(s + "T00:00:00Z");
const f = (x: string, t: "n" | "s" = "n") => ({ t, f: x });
function dinhDang(ws: XLSX.WorkSheet, cot: string, tu: number, den: number, z: string) {
  for (let n = tu; n <= den; n++) for (const c of cot) { const x = ws[c + n]; if (x && (x.t === "n" || x.f)) x.z = z; }
}
function fileExcel(ngay: string, ca: any[], ton: any[], phieu: any[], ten: (id: string) => string): Uint8Array {
  const wb = XLSX.utils.book_new();
  // 1. Doanh thu tháng
  const R0 = 3, a = R0 + 1, b = R0 + Math.max(ca.length, 1), T = b + 1;
  const dt: any[][] = [[`Doanh thu Túc Tắc Tea – tháng ${ngay.slice(5, 7)}/${ngay.slice(0, 4)} (tới ${vnNgay(ngay)})`], [],
    ["Ngày", "Thứ", "Tiền mặt", "Chuyển khoản / QR", "Thẻ", "TỔNG TẠI QUÁN", "GrabFood", "ShopeeFood", "App khác", "TỔNG APP", "TỔNG NGÀY", "Đơn tại quán", "Đơn app", "Tổng đơn", "TB / đơn", "% App", "Số đơn hủy", "Giá trị hủy", "Tỷ lệ hủy", "Người chốt", "Ghi chú"]];
  if (!ca.length) dt.push(["Chưa có ngày nào chốt ca"]);
  ca.forEach((r, i) => { const n = a + i; dt.push([ngayX(r.ngay), THU[ngayX(r.ngay).getUTCDay()], Number(r.tien_mat), Number(r.chuyen_khoan), Number(r.tien_the), f(`SUM(C${n}:E${n})`),
    Number(r.grab), Number(r.shopee), Number(r.app_khac), f(`SUM(G${n}:I${n})`), f(`F${n}+J${n}`), Number(r.so_don_quan), Number(r.so_don_app), f(`L${n}+M${n}`),
    f(`IF(N${n}>0,K${n}/N${n},0)`), f(`IF(K${n}>0,J${n}/K${n},0)`), Number(r.so_don_huy), Number(r.tien_huy), f(`IF(N${n}+Q${n}>0,Q${n}/(N${n}+Q${n}),0)`), ten(r.nguoi_tao), r.ghi_chu ?? ""]); });
  const C = "CDEFGHIJKLMN".split("");
  dt.push(["TỔNG THÁNG", "", ...C.map((c) => f(`SUM(${c}${a}:${c}${b})`)), f(`IF(N${T}>0,K${T}/N${T},0)`), f(`IF(K${T}>0,J${T}/K${T},0)`), f(`SUM(Q${a}:Q${b})`), f(`SUM(R${a}:R${b})`), f(`IF(N${T}+Q${T}>0,Q${T}/(N${T}+Q${T}),0)`)]);
  dt.push(["TB / NGÀY", "", ...C.map((c) => f(`IFERROR(AVERAGE(${c}${a}:${c}${b}),0)`))]);
  dt.push(["CAO NHẤT", "", ...C.map((c) => f(`MAX(${c}${a}:${c}${b})`))]);
  const w1 = XLSX.utils.aoa_to_sheet(dt, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(w1, "CDEFGHIJKOR", a, T + 2, "#,##0"); dinhDang(w1, "PS", a, T, "0.0%");
  w1["!cols"] = [12, 5, 13, 15, 11, 15, 12, 12, 11, 13, 15, 10, 9, 9, 11, 7, 9, 11, 9, 16, 36].map((w) => ({ wch: w }));
  XLSX.utils.book_append_sheet(wb, w1, "Doanh thu thang");
  // 2. Tồn kho
  const K0 = 3, tk: any[][] = [[`Tồn kho lúc ${vnNgay(ngay)} 22:00 – chỉ tính phiếu đã duyệt`], [],
    ["Nhóm", "Mã", "Tên hàng", "ĐVT", "SL kiểm kê gần nhất", "Ngày kiểm kê", "Nhập sau kiểm kê", "Xuất + hư hỏng sau kiểm kê", "Tồn", "Mức tối thiểu", "Trạng thái", "Cần nhập thêm"]];
  ton.forEach((r, i) => { const n = K0 + 1 + i;
    tk.push([r.nhom, r.ma, r.ten, r.dvt ?? "", Number(r.sl_kiem_ke ?? 0), r.ngay_kiem_ke ? ngayX(r.ngay_kiem_ke) : "", Number(r.nhap_sau_kk), Number(r.xuat_sau_kk), f(`E${n}+G${n}-H${n}`),
      r.muc_toi_thieu == null ? "" : Number(r.muc_toi_thieu),
      r.trang_thai === "chua" ? "Chưa nhập" : f(`IF(I${n}<=0,"Hết hàng",IF(AND(J${n}<>"",I${n}<=J${n}),"Sắp hết","Còn hàng"))`, "s"),
      f(`IF(J${n}="",0,MAX(0,J${n}-I${n}))`)]); });
  const w2 = XLSX.utils.aoa_to_sheet(tk, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(w2, "EGHIJL", K0 + 1, K0 + ton.length, "#,##0.###");
  w2["!cols"] = [6, 9, 32, 7, 12, 12, 12, 16, 10, 12, 11, 12].map((w) => ({ wch: w }));
  w2["!autofilter"] = { ref: `A${K0}:L${K0 + ton.length}` };
  XLSX.utils.book_append_sheet(wb, w2, "Ton kho");
  // 3. Phiếu trong ngày (một dòng cho mỗi mặt hàng)
  const pk: any[][] = [["Số phiếu", "Loại", "Trạng thái", "Người gửi", "Gửi lúc", "Mã", "Tên hàng / Đơn", "SL", "ĐVT", "NCC", "Tiền", "Người duyệt", "Ghi chú"]];
  for (const p of phieu) {
    const ds = p.loai === "HD" ? [{ ma: "", ten: "Đơn " + (p.ma_don ?? ""), sl: "", dvt: "" }] : (p.dong ?? []);
    for (const d of ds) pk.push([p.so, LOAI[p.loai] ?? p.loai, STP[p.trang_thai] ?? p.trang_thai, ten(p.nguoi_gui), new Date(p.gui_luc).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" }),
      d.ma ?? "", d.ten ?? "", d.sl === "" || d.sl == null ? "" : Number(d.sl), d.dvt ?? "", p.ncc ?? "", Number(p.tien) || "", p.nguoi_duyet ? ten(p.nguoi_duyet) : "",
      [d.ghi_chu, p.ghi_chu, p.ghi_chu_duyet && "Duyệt: " + p.ghi_chu_duyet].filter(Boolean).join(" | ")]);
  }
  if (pk.length === 1) pk.push(["Không có phiếu nào trong ngày"]);
  const w3 = XLSX.utils.aoa_to_sheet(pk);
  w3["!cols"] = [16, 16, 11, 16, 18, 9, 30, 8, 7, 14, 12, 16, 40].map((w) => ({ wch: w }));
  XLSX.utils.book_append_sheet(wb, w3, "Phieu trong ngay");
  return new Uint8Array(XLSX.write(wb, { type: "array", bookType: "xlsx" }));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  try {
    const b = await req.json().catch(() => ({}));
    if (b.khoa) return json({ khoa: (await khoaPush()).cong });
    if (b.bao_cao === "ngay") return await baoCaoNgay();
    if (typeof b.id === "string") return await xuLyPhieu(b.id);
    return json({ loi: "body khong hop le" }, 400);
  } catch (e) {
    console.error(e);
    return json({ loi: String((e as any)?.message ?? e) }, 500);
  }
});
