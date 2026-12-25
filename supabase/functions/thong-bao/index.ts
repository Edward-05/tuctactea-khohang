// Thông báo của app phiếu kho Túc Tắc Tea: email (Gmail SMTP cổng 465) + thông báo đẩy (Web Push).
// Ba cách gọi (tắt "Verify JWT"; nội dung luôn đọc lại từ CSDL nên body giả mạo không đổi được thư):
//   {"id": "<phieu id>"}     trigger 003 gọi khi có phiếu mới / phiếu được duyệt hoặc từ chối.
//                             Phiếu được duyệt mà làm hàng hết / sắp hết → cảnh báo tồn kho.
//   {"bao_cao": "ngay"}       pg_cron gọi theo giờ cài trong app (017, mặc định 22:00). Mỗi ngày gửi tối đa 1 lần.
//   {"bao_cao": "thang"}      pg_cron gọi 7:00 ngày 1 (008): báo cáo trọn tháng trước, đúng số ngày theo lịch.
//   {"bao_cao": "nam"}        pg_cron gọi 7:00 ngày 1/1 (008): báo cáo trọn năm trước. Mỗi kỳ gửi 1 lần.
//   {"khoa": 1}               app lấy khóa công khai để bật thông báo đẩy (tự tạo khóa lần đầu).
// Secrets: SMTP_USER, SMTP_PASS. Tùy chọn: BAO_CAO_CC (email phụ, cách nhau dấu phẩy), APP_URL.
import nodemailer from "npm:nodemailer@6.9.16";
import { createClient } from "npm:@supabase/supabase-js@2";
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import * as XLSX from "npm:xlsx@0.18.5";

const LOAI: Record<string, string> = { NH: "Nhập hàng", XD: "Xuất dùng", KK: "Kiểm kê", HH: "Hư hỏng / hủy hàng", HD: "Hủy đơn POS", TR: "Trả hàng NCC", DH: "Đặt hàng (order)", KH: "Khác" };
const MAU: Record<string, string> = { NH: "#1d6fd6", KK: "#7a3db8", HH: "#e0701b", HD: "#d32f2f", KH: "#6b7480", XD: "#0e7c86", TR: "#a1527a", DH: "#6d4c41" };
const NOI_BO = "@tuctactea.app";
const CC = (Deno.env.get("BAO_CAO_CC") ?? "").split(",").map((x) => x.trim()).filter(Boolean);
const APP = Deno.env.get("APP_URL") ?? "https://khohangtuctactea.feastack.com/";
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

type ND = { id: string; ten: string | null; ten_dang_nhap: string | null; email: string | null; vai_tro: string; quyen?: string[] | null };
async function nguoiDung(): Promise<ND[]> {
  const { data, error } = await db.from("nguoi_dung").select("id,ten,ten_dang_nhap,email,vai_tro,quyen");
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
    // Người duyệt: chủ, quản lý; trưởng ca có quyền duyệt (trừ phiếu hủy đơn POS)
    const nhan = nd.filter((u) => u.id !== p.nguoi_gui && (["chu", "quan_ly"].includes(u.vai_tro) ||
      (u.vai_tro === "truong_ca" && (u.quyen ?? []).includes("duyet"))));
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
    if (ok && ["HH", "XD", "KK", "TR"].includes(p.loai)) kq.canh_bao = await canhBaoTon(p, nd);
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

/* ---------- Dữ liệu dùng chung cho báo cáo ---------- */
const THU = ["CN", "T2", "T3", "T4", "T5", "T6", "T7"];
const STP: Record<string, string> = { cho: "Chờ duyệt", ok: "Đã duyệt", tuchoi: "Từ chối" };
const ngayX = (s: string) => new Date(s + "T00:00:00Z");
const f = (x: string, t: "n" | "s" = "n") => ({ t, f: x });
const iso = (d: Date) => d.toISOString().slice(0, 10);
/** Mọi ngày từ tu tới den (theo lịch thật: tháng 2 có 28/29 ngày, năm nhuận...). */
function cacNgay(tu: string, den: string) {
  const r: string[] = [];
  for (let d = ngayX(tu); iso(d) <= den; d = new Date(d.getTime() + 864e5)) r.push(iso(d));
  return r;
}
const cuoiThang = (y: number, m: number) => iso(new Date(Date.UTC(y, m, 0)));   // m: 1..12
const HD_TT: Record<string, string> = { het_han: "Đã hết hạn", sap_het_han: "Sắp hết hạn", con_han: "Còn hạn" };
const coPS = (r: any) => [r.nhap, r.dung, r.huy, r.tra, r.chenh_kk].some((x) => Number(x) !== 0);
function chk<T>(r: { data: T | null; error: any }): T { if (r.error) throw r.error; return r.data as T; }

type Ky = { ten: string; tu: string; den: string };
async function duLieuKy(k: Ky) {
  const [nd, ca, nxt, dong, ph, hd, hang] = await Promise.all([
    nguoiDung(),
    db.from("chot_ca").select("*").gte("ngay", k.tu).lte("ngay", k.den).order("ngay").then(chk),
    db.rpc("nxt", { p_tu: k.tu, p_den: k.den }).then(chk),
    db.from("kho_dong").select("*").gte("ngay", k.tu).lte("ngay", k.den).in("loai", ["NH", "XD", "HH", "TR"]).order("ngay").order("gui_luc").then(chk),
    db.from("phieu").select("*").gte("ngay", k.tu).lte("ngay", k.den).order("ngay").order("gui_luc").then(chk),
    db.from("han_dung").select("*").then(chk),
    db.from("hang").select("ma,ten,dvt,nhom").then(chk),
  ]);
  const H = new Map((hang as any[]).map((h) => [h.ma, h]));
  const ten = (uid: string) => { const u = nd.find((x) => x.id === uid); return u?.ten || u?.ten_dang_nhap || ""; };
  return { nd, ca: ca as any[], nxt: nxt as any[], dong: dong as any[], phieu: ph as any[], hd: hd as any[], H, ten };
}
type DL = Awaited<ReturnType<typeof duLieuKy>>;

/* ---------- Các sheet Excel (công thức để đối chiếu, sửa số là tự tính lại) ---------- */
function dinhDang(ws: XLSX.WorkSheet, cot: string, tu: number, den: number, z: string) {
  for (let n = tu; n <= den; n++) for (const c of cot) { const x = ws[c + n]; if (x && (x.t === "n" || x.f)) x.z = z; }
}
const cols = (ws: XLSX.WorkSheet, w: number[]) => { ws["!cols"] = w.map((x) => ({ wch: x })); };

/** Doanh thu từng ngày, liệt kê ĐỦ mọi ngày của kỳ (ngày chưa chốt ca để trống). */
function sheetDoanhThu(tieuDe: string, ngays: string[], ca: any[], ten: (id: string) => string) {
  const R0 = 3, a = R0 + 1, b = R0 + ngays.length, T = b + 1, M = new Map(ca.map((r) => [r.ngay, r]));
  const dt: any[][] = [[tieuDe], [], ["Ngày", "Thứ", "Tiền mặt", "Chuyển khoản / QR", "Thẻ", "TỔNG TẠI QUÁN", "GrabFood", "ShopeeFood", "App khác", "TỔNG APP", "TỔNG NGÀY",
    "Đơn tại quán", "Đơn app", "Tổng đơn", "TB / đơn", "% App", "Số đơn hủy", "Giá trị hủy", "Tỷ lệ hủy", "Người chốt", "Ghi chú"]];
  ngays.forEach((d, i) => {
    const n = a + i, r = M.get(d), v = (k: string) => r ? Number(r[k]) : null;
    dt.push([ngayX(d), THU[ngayX(d).getUTCDay()], v("tien_mat"), v("chuyen_khoan"), v("tien_the"), f(`SUM(C${n}:E${n})`), v("grab"), v("shopee"), v("app_khac"),
      f(`SUM(G${n}:I${n})`), f(`F${n}+J${n}`), v("so_don_quan"), v("so_don_app"), f(`SUM(L${n}:M${n})`), f(`IF(N${n}>0,K${n}/N${n},0)`), f(`IF(K${n}>0,J${n}/K${n},0)`),
      v("so_don_huy"), v("tien_huy"), f(`IF(N${n}+Q${n}>0,Q${n}/(N${n}+Q${n}),0)`), r ? ten(r.nguoi_tao) : "Chưa chốt ca", r?.ghi_chu ?? ""]);
  });
  const C = "CDEFGHIJKLMN".split("");
  dt.push(["TỔNG KỲ", f(`COUNT(C${a}:C${b})&" ngày chốt / ${ngays.length}"`, "s"), ...C.map((c) => f(`SUM(${c}${a}:${c}${b})`)), f(`IF(N${T}>0,K${T}/N${T},0)`),
    f(`IF(K${T}>0,J${T}/K${T},0)`), f(`SUM(Q${a}:Q${b})`), f(`SUM(R${a}:R${b})`), f(`IF(N${T}+Q${T}>0,Q${T}/(N${T}+Q${T}),0)`)]);
  dt.push(["TB / NGÀY CHỐT", "", ...C.map((c) => f(`IFERROR(AVERAGE(${c}${a}:${c}${b}),0)`))]);
  dt.push(["CAO NHẤT", "", ...C.map((c) => f(`MAX(${c}${a}:${c}${b})`))]);
  const ws = XLSX.utils.aoa_to_sheet(dt, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(ws, "CDEFGHIJKOR", a, T + 2, "#,##0"); dinhDang(ws, "PS", a, T, "0.0%");
  cols(ws, [12, 14, 13, 15, 11, 15, 12, 12, 11, 13, 15, 10, 9, 9, 11, 7, 9, 11, 9, 16, 36]);
  ws["!autofilter"] = { ref: `A${R0}:U${b}` };
  return { ws, a, b };
}

/** Doanh thu theo tháng, tính bằng công thức từ sheet doanh thu từng ngày. */
function sheetTheoThang(nam: number, sh: string, a: number, b: number) {
  const r = (c: string) => `'${sh}'!$${c}$${a}:$${c}$${b}`;
  const sp = (c: string, n: number) => f(`SUMPRODUCT((MONTH(${r("A")})=${n})*${r(c)})`);
  const dt: any[][] = [[`Doanh thu Túc Tắc Tea – năm ${nam} theo tháng`], [],
    ["Tháng", "Số ngày", "Ngày đã chốt", "TỔNG TẠI QUÁN", "TỔNG APP", "TỔNG DOANH THU", "% App", "Đơn tại quán", "Đơn app", "Tổng đơn", "TB / đơn", "TB / ngày chốt", "Đơn hủy", "Giá trị hủy", "So với tháng trước"]];
  for (let m = 1; m <= 12; m++) {
    const n = 3 + m;
    dt.push([`Tháng ${m}`, Number(cuoiThang(nam, m).slice(8)), f(`SUMPRODUCT((MONTH(${r("A")})=${m})*(${r("C")}<>""))`),
      sp("F", m), sp("J", m), f(`D${n}+E${n}`), f(`IF(F${n}>0,E${n}/F${n},0)`), sp("L", m), sp("M", m), f(`H${n}+I${n}`), f(`IF(J${n}>0,F${n}/J${n},0)`),
      f(`IF(C${n}>0,F${n}/C${n},0)`), sp("Q", m), sp("R", m), m === 1 ? "" : f(`IF(F${n - 1}>0,F${n}/F${n - 1}-1,"")`)]);
  }
  dt.push(["CẢ NĂM", f("SUM(B4:B15)"), f("SUM(C4:C15)"), f("SUM(D4:D15)"), f("SUM(E4:E15)"), f("SUM(F4:F15)"), f("IF(F16>0,E16/F16,0)"), f("SUM(H4:H15)"), f("SUM(I4:I15)"),
    f("SUM(J4:J15)"), f("IF(J16>0,F16/J16,0)"), f("IF(C16>0,F16/C16,0)"), f("SUM(M4:M15)"), f("SUM(N4:N15)")]);
  dt.push(["TB / THÁNG", "", "", f("AVERAGE(D4:D15)"), f("AVERAGE(E4:E15)"), f("AVERAGE(F4:F15)")]);
  const ws = XLSX.utils.aoa_to_sheet(dt);
  dinhDang(ws, "DEFKLN", 4, 17, "#,##0"); dinhDang(ws, "GO", 4, 16, "0.0%");
  cols(ws, [10, 8, 11, 16, 14, 16, 7, 11, 9, 9, 11, 13, 8, 11, 14]);
  return ws;
}

/** Nhập - xuất - tồn: Tồn cuối = Tồn đầu + Nhập − Dùng − Hủy − Trả + Chênh lệch kiểm kê. */
function sheetNXT(tieuDe: string, rows: any[], thang?: string) {
  const R0 = 3, a = R0 + 1, off = thang ? 1 : 0;
  const dau = [...(thang ? ["Tháng"] : []), "Nhóm", "Mã", "Tên hàng", "ĐVT", "Tồn đầu kỳ", "Nhập", "Xuất dùng", "Tiêu hủy", "Trả NCC", "Chênh lệch kiểm kê", "Tồn cuối kỳ"];
  const L = (i: number) => String.fromCharCode(65 + i + off);
  const dt: any[][] = [[tieuDe], [], dau];
  rows.forEach((r, i) => {
    const n = a + i;
    dt.push([...(thang ? [r.thang] : []), r.nhom, r.ma, r.ten, r.dvt ?? "", Number(r.ton_dau), Number(r.nhap), Number(r.dung), Number(r.huy), Number(r.tra), Number(r.chenh_kk),
      f(`${L(4)}${n}+${L(5)}${n}-${L(6)}${n}-${L(7)}${n}-${L(8)}${n}+${L(9)}${n}`)]);
  });
  if (!rows.length) dt.push(["Không có phát sinh"]);
  const ws = XLSX.utils.aoa_to_sheet(dt);
  dinhDang(ws, "EFGHIJKL", a, a + rows.length, "#,##0.###");
  cols(ws, [...(thang ? [9] : []), 6, 9, 30, 7, 11, 10, 10, 10, 10, 12, 11]);
  if (rows.length) ws["!autofilter"] = { ref: `A${R0}:${L(10)}${R0 + rows.length}` };
  return ws;
}

/** Từng dòng hàng của phiếu nhập / dùng / hủy / trả trong kỳ. */
function sheetDong(dong: any[], phieu: any[], H: Map<string, any>, ten: (id: string) => string) {
  const P = new Map(phieu.map((p) => [p.id, p]));
  const dt: any[][] = [["Ngày", "Số phiếu", "Loại", "Nhà cung cấp", "Mã", "Tên hàng", "SL", "ĐVT", "Hạn sử dụng", "Tiền cả phiếu", "Người gửi", "Lý do / ghi chú"]];
  for (const d of dong) {
    const p = P.get(d.phieu_id), h = H.get(d.ma);
    dt.push([ngayX(d.ngay), d.so, LOAI[d.loai] ?? d.loai, d.ncc ?? "", d.ma, h?.ten ?? "", Number(d.sl), h?.dvt ?? "", d.hsd ? ngayX(d.hsd) : "",
      p && Number(p.tien) ? Number(p.tien) : "", p ? ten(p.nguoi_gui) : "", p?.ghi_chu ?? ""]);
  }
  if (dt.length === 1) dt.push(["Không có phát sinh"]);
  const ws = XLSX.utils.aoa_to_sheet(dt, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(ws, "J", 2, dt.length, "#,##0"); dinhDang(ws, "G", 2, dt.length, "#,##0.###");
  cols(ws, [11, 16, 16, 16, 9, 28, 8, 7, 12, 13, 14, 36]);
  if (dong.length) ws["!autofilter"] = { ref: `A1:L${dt.length}` };
  return ws;
}

/** Tiền nhập hàng theo phiếu và theo nhà cung cấp. */
function sheetTienNhap(phieu: any[]) {
  const nh = phieu.filter((p) => p.loai === "NH" && p.trang_thai === "ok");
  const ncc = [...new Set(nh.map((p) => p.ncc || "(không ghi)"))];
  const n1 = nh.length + 1;
  const dt: any[][] = [["Ngày", "Số phiếu", "Nhà cung cấp", "Tiền nhập", "", "Nhà cung cấp", "Số phiếu", "Tổng tiền"]];
  nh.forEach((p, i) => { dt.push([ngayX(p.ngay), p.so, p.ncc || "(không ghi)", Number(p.tien)]); });
  ncc.forEach((x, i) => {
    const row = dt[i + 1] ?? (dt[i + 1] = ["", "", "", ""]);
    row[4] = ""; row[5] = x; row[6] = f(`COUNTIF(C$2:C$${n1},F${i + 2})`); row[7] = f(`SUMIF(C$2:C$${n1},F${i + 2},D$2:D$${n1})`);
  });
  dt.push(["TỔNG", f(`COUNTA(B2:B${n1})&" phiếu"`, "s"), "", f(`SUM(D2:D${n1})`)]);
  const ws = XLSX.utils.aoa_to_sheet(dt, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(ws, "DH", 2, dt.length, "#,##0");
  cols(ws, [11, 16, 20, 14, 3, 20, 9, 14]);
  return ws;
}

function sheetHanDung(hd: any[]) {
  const dt: any[][] = [["Trạng thái", "Mã", "Tên hàng", "ĐVT", "Số phiếu nhập", "Ngày nhập", "NCC", "SL nhập", "Ước tính còn lại", "Hạn sử dụng", "Còn (ngày)"]];
  for (const r of hd) dt.push([HD_TT[r.trang_thai] ?? r.trang_thai, r.ma, r.ten, r.dvt ?? "", r.so, ngayX(r.ngay_nhap), r.ncc ?? "", Number(r.sl_nhap), Number(r.con_lai), ngayX(r.hsd), Number(r.so_ngay)]);
  if (dt.length === 1) dt.push(["Chưa có hàng nào được ghi hạn sử dụng"]);
  dt.push([], ["Còn lại ước tính theo cách dùng hàng nhập trước trước (lô cũ hết trước)."]);
  const ws = XLSX.utils.aoa_to_sheet(dt, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(ws, "HI", 2, dt.length, "#,##0.###");
  cols(ws, [13, 9, 28, 7, 16, 11, 16, 9, 14, 12, 10]);
  return ws;
}

function sheetTon(ngay: string, ton: any[]) {
  const K0 = 3, tk: any[][] = [[`Tồn kho lúc gửi báo cáo ${vnNgay(ngay)} – chỉ tính phiếu đã duyệt`], [],
    ["Nhóm", "Mã", "Tên hàng", "ĐVT", "SL kiểm kê gần nhất", "Ngày kiểm kê", "Nhập sau kiểm kê", "Dùng + hủy + trả sau kiểm kê", "Tồn", "Mức tối thiểu", "Trạng thái", "Cần nhập thêm"]];
  ton.forEach((r, i) => { const n = K0 + 1 + i;
    tk.push([r.nhom, r.ma, r.ten, r.dvt ?? "", Number(r.sl_kiem_ke ?? 0), r.ngay_kiem_ke ? ngayX(r.ngay_kiem_ke) : "", Number(r.nhap_sau_kk), Number(r.xuat_sau_kk), f(`E${n}+G${n}-H${n}`),
      r.muc_toi_thieu == null ? "" : Number(r.muc_toi_thieu),
      r.trang_thai === "chua" ? "Chưa nhập" : f(`IF(I${n}<=0,"Hết hàng",IF(AND(J${n}<>"",I${n}<=J${n}),"Sắp hết","Còn hàng"))`, "s"),
      f(`IF(J${n}="",0,MAX(0,J${n}-I${n}))`)]); });
  const ws = XLSX.utils.aoa_to_sheet(tk, { cellDates: true, dateNF: "dd/mm/yyyy" });
  dinhDang(ws, "EGHIJL", K0 + 1, K0 + ton.length, "#,##0.###");
  cols(ws, [6, 9, 32, 7, 12, 12, 12, 16, 10, 12, 11, 12]);
  ws["!autofilter"] = { ref: `A${K0}:L${K0 + ton.length}` };
  return ws;
}

function sheetPhieu(phieu: any[], ten: (id: string) => string) {
  const pk: any[][] = [["Số phiếu", "Loại", "Trạng thái", "Người gửi", "Gửi lúc", "Mã", "Tên hàng / Đơn", "SL", "ĐVT", "HSD", "NCC", "Tiền", "Người duyệt", "Ghi chú"]];
  for (const p of phieu) {
    const ds = p.loai === "HD" ? [{ ma: "", ten: "Đơn " + (p.ma_don ?? ""), sl: "", dvt: "" }] : (p.dong ?? []);
    for (const d of ds) pk.push([p.so, LOAI[p.loai] ?? p.loai, STP[p.trang_thai] ?? p.trang_thai, ten(p.nguoi_gui), new Date(p.gui_luc).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" }),
      d.ma ?? "", d.ten ?? "", d.sl === "" || d.sl == null ? "" : Number(d.sl), d.dvt ?? "", d.hsd ? vnNgay(d.hsd) : "", p.ncc ?? "", Number(p.tien) || "", p.nguoi_duyet ? ten(p.nguoi_duyet) : "",
      [d.ghi_chu, p.ghi_chu, p.ghi_chu_duyet && "Duyệt: " + p.ghi_chu_duyet].filter(Boolean).join(" | ")]);
  }
  if (pk.length === 1) pk.push(["Không có phiếu nào"]);
  const ws = XLSX.utils.aoa_to_sheet(pk);
  cols(ws, [16, 16, 11, 16, 18, 9, 30, 8, 7, 11, 14, 12, 16, 40]);
  return ws;
}
const xlsx = (wb: XLSX.WorkBook) => new Uint8Array(XLSX.write(wb, { type: "array", bookType: "xlsx" }));

/* ---------- Phần thư dùng chung ---------- */
const h3 = (t: string) => `<h3 style="font-size:15px;margin:18px 0 6px">${t}</h3>`;
const mo = (t: string) => `<p style="color:#5f6b7a;font-size:13px;margin:4px 0">${t}</p>`;
const pt = (x: number, t: number) => t ? Math.round(100 * x / t) + "%" : "–";
function tongCa(ca: any[]) {
  const S = (k: string) => ca.reduce((s, r) => s + Number(r[k] ?? 0), 0);
  return { S, tong: S("tong"), quan: S("tai_quan"), app: S("app"), don: S("so_don") };
}
function bangDoanhThu(ca: any[], soNgay: number, ky = true) {
  const { S, tong, quan, app, don } = tongCa(ca);
  const max = ca.reduce((m, r) => !m || Number(r.tong) > Number(m.tong) ? r : m, null as any);
  return bang(["Kênh", "Khoản", "Số tiền", "Số đơn"], [
    [`<b style="color:#1e7a46">Bán tại quán</b>`, "Tiền mặt", tien(S("tien_mat")), ""], ["", "Chuyển khoản / QR", tien(S("chuyen_khoan")), ""], ["", "Thẻ", tien(S("tien_the")), ""],
    ["", `<b style="color:#1e7a46">Tổng tại quán (${pt(quan, tong)})</b>`, `<b style="color:#1e7a46">${tien(quan)}</b>`, so(S("so_don_quan"))],
    [`<b style="color:#c2410c">App giao đồ ăn</b>`, "GrabFood", tien(S("grab")), ""], ["", "ShopeeFood", tien(S("shopee")), ""], ["", "App khác", tien(S("app_khac")), ""],
    ["", `<b style="color:#c2410c">Tổng app (${pt(app, tong)})</b>`, `<b style="color:#c2410c">${tien(app)}</b>`, so(S("so_don_app"))],
    ["<b>TỔNG</b>", "", `<b>${tien(tong)}</b>`, `<b>${so(don)}</b>`],
    ["", "Trung bình / đơn", don ? tien(Math.round(tong / don)) : "–", ""],
    ...(ky ? [["", `Trung bình / ngày (${ca.length}/${soNgay} ngày đã chốt ca)`, ca.length ? tien(Math.round(tong / ca.length)) : "–", ""]] : []),
    ...(ky && max ? [["", `Ngày cao nhất: ${vnNgay(max.ngay)}`, tien(max.tong), so(max.so_don)]] : []),
    ["", "Đơn hủy", tien(S("tien_huy")), so(S("so_don_huy"))]], [2, 3]);
}
function bangNXT(rows: any[], toiDa = 40) {
  const ps = rows.filter(coPS);
  if (!ps.length) return `<p style="color:#5f6b7a">Không có nhập, dùng, hủy hay trả hàng nào.</p>`;
  const sl = (x: any, dvt?: string) => Number(x) ? so(x) + (dvt ? " " + esc(dvt) : "") : "";
  return bang(["Hàng", "Tồn đầu", "Nhập", "Dùng", "Hủy", "Trả", "Chênh KK", "Tồn cuối"], ps.slice(0, toiDa).map((r) => [
    `${esc(r.ten)} <span style="color:#8a94a0">${esc(r.ma)}</span>`, so(r.ton_dau), sl(r.nhap), sl(r.dung), sl(r.huy), sl(r.tra),
    Number(r.chenh_kk) ? `<span style="color:#b26a00">${Number(r.chenh_kk) > 0 ? "+" : ""}${so(r.chenh_kk)}</span>` : "", `<b>${so(r.ton_cuoi)}</b> ${esc(r.dvt ?? "")}`]), [1, 2, 3, 4, 5, 6, 7])
    + (ps.length > toiDa ? mo(`… và ${ps.length - toiDa} mặt hàng khác, xem đủ trong file Excel.`) : "");
}
function bangHanDung(hd: any[]) {
  const can = hd.filter((r) => r.trang_thai !== "con_han");
  if (!can.length) return `<p style="color:#1e8e3e">Không có hàng hết hạn hoặc sắp hết hạn (trong 3 ngày).</p>`;
  return bang(["Hàng", "Lô nhập", "Còn lại (ước tính)", "Hạn dùng", "Tình trạng"], can.map((r) => [esc(r.ten), `${esc(r.so)} · ${vnNgay(r.ngay_nhap)}`, `${so(r.con_lai)} ${esc(r.dvt ?? "")}`,
    vnNgay(r.hsd), r.trang_thai === "het_han" ? `<b style="color:#d32f2f">Hết hạn ${-r.so_ngay} ngày</b>` : `<b style="color:#b26a00">${r.so_ngay ? "Còn " + r.so_ngay + " ngày" : "Hết hạn hôm nay"}</b>`]), [2]);
}
function bangNhap(phieu: any[]) {
  const nh = phieu.filter((p) => p.loai === "NH" && p.trang_thai === "ok");
  if (!nh.length) return `<p style="color:#5f6b7a">Không có phiếu nhập hàng nào được duyệt.</p>`;
  const g = new Map<string, { n: number; t: number }>();
  for (const p of nh) { const k = p.ncc || "(không ghi)"; const x = g.get(k) ?? { n: 0, t: 0 }; x.n++; x.t += Number(p.tien) || 0; g.set(k, x); }
  const tong = nh.reduce((s, p) => s + (Number(p.tien) || 0), 0);
  return bang(["Nhà cung cấp", "Số phiếu", "Tiền nhập"], [...[...g].sort((a, b) => b[1].t - a[1].t).map(([k, v]) => [esc(k), so(v.n), tien(v.t)]), ["<b>Tổng</b>", `<b>${so(nh.length)}</b>`, `<b>${tien(tong)}</b>`]], [1, 2]);
}
function bangHuyTra(dong: any[], H: Map<string, any>, phieu: any[]) {
  const P = new Map(phieu.map((p) => [p.id, p]));
  const ds = dong.filter((d) => d.loai === "HH" || d.loai === "TR");
  if (!ds.length) return `<p style="color:#5f6b7a">Không có hàng tiêu hủy hay trả nhà cung cấp.</p>`;
  return bang(["Ngày", "Loại", "Hàng", "SL", "Lý do"], ds.slice(0, 40).map((d) => [vnNgay(d.ngay), d.loai === "HH" ? `<span style="color:#e0701b">Tiêu hủy</span>` : `<span style="color:#a1527a">Trả NCC</span>`,
    esc(H.get(d.ma)?.ten ?? d.ma), `${so(d.sl)} ${esc(H.get(d.ma)?.dvt ?? "")}`, esc(P.get(d.phieu_id)?.ghi_chu ?? "")]), [3]);
}

/* ---------- Báo cáo cuối ngày ---------- */
/* Nợ nhà cung cấp quá hạn / tới hạn trong 3 ngày. Cách tính giống app: tiền phiếu nhập - trả ngay, rồi trừ dần
   hàng trả lại và các lần trả sau vào phiếu cũ nhất trước. */
async function noTheoHan(ngay: string) {
  const layHet = async (q: () => any) => {
    const ra: any[] = [];
    for (let i = 0; ; i += 1000) {
      const d = (await q().range(i, i + 999).then(chk)) as any[];
      ra.push(...d);
      if (d.length < 1000) return ra;
    }
  };
  const [ph, tc] = await Promise.all([
    layHet(() => db.from("phieu").select("so,loai,ngay,gui_luc,ncc,tien,da_tra,han_tra").eq("trang_thai", "ok").in("loai", ["NH", "TR"]).gt("tien", 0).order("gui_luc")),
    layHet(() => db.from("thu_chi").select("ncc,so_tien,trang_thai").eq("nhom", "tra_ncc").order("ngay")),
  ]);
  const M = new Map<string, { ten: string; tru: number; ds: any[] }>();
  const lay = (n: unknown) => {
    const k = String(n ?? "").trim().toLowerCase();
    if (!M.has(k)) M.set(k, { ten: String(n ?? "").trim() || "(chưa ghi nhà cung cấp)", tru: 0, ds: [] });
    return M.get(k)!;
  };
  for (const p of ph) p.loai === "NH" ? lay(p.ncc).ds.push(p) : (lay(p.ncc).tru += Number(p.tien));
  for (const t of tc) if ((t.trang_thai || "ok") === "ok") lay(t.ncc).tru += Number(t.so_tien);
  const han = new Date(Date.parse(ngay + "T00:00:00Z") + 3 * 864e5).toISOString().slice(0, 10);
  const ra: { ncc: string; so: string; han: string; con: number; qua: boolean }[] = [];
  for (const o of M.values()) {
    o.ds.sort((a, b) => a.ngay.localeCompare(b.ngay) || String(a.gui_luc).localeCompare(String(b.gui_luc)));
    for (const p of o.ds) {
      const no = Math.max(0, Number(p.tien) - Number(p.da_tra || 0)), t = Math.min(no, o.tru);
      o.tru -= t;
      const con = no - t;
      if (con > 0 && p.han_tra && p.han_tra <= han) ra.push({ ncc: o.ten, so: p.so, han: p.han_tra, con, qua: p.han_tra < ngay });
    }
  }
  return ra.sort((a, b) => a.han.localeCompare(b.han));
}

async function baoCaoNgay() {
  const ngay = homNay();
  const { error: dup } = await db.from("bao_cao_da_gui").insert({ ngay });
  if (dup) return json({ ok: "da gui" });
  const thang = ngay.slice(0, 7);
  const [d, tk, thangCa, phAll] = await Promise.all([
    duLieuKy({ ten: "ngày", tu: ngay, den: ngay }),
    db.from("ton_kho").select("*").order("nhom").order("ma").then(chk),
    db.from("chot_ca").select("*").gte("ngay", thang + "-01").lte("ngay", ngay).order("ngay").then(chk),
    db.from("phieu").select("*").eq("ngay", ngay).order("gui_luc").then(chk),
  ]);
  const ton = tk as any[], caT = thangCa as any[], phieu = phAll as any[];
  const ca = d.ca[0];
  const no = await noTheoHan(ngay).catch((e) => { console.error(e); return null; });
  const quaHan = (no ?? []).filter((r) => r.qua);
  const ct = tongCa(caT);
  const het = ton.filter((r) => r.trang_thai === "het"), sap = ton.filter((r) => r.trang_thai === "sap_het");
  const hhd = d.hd.filter((r) => r.trang_thai !== "con_han");
  const dem = (fn: (p: any) => boolean) => phieu.filter(fn).length;

  const wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(wb, sheetDoanhThu(`Doanh thu Túc Tắc Tea – tháng ${thang.slice(5)}/${thang.slice(0, 4)} (tới ${vnNgay(ngay)})`, cacNgay(thang + "-01", ngay), caT, d.ten).ws, "Doanh thu thang");
  XLSX.utils.book_append_sheet(wb, sheetNXT(`Nhập - xuất - tồn ngày ${vnNgay(ngay)}`, d.nxt.filter(coPS)), "Kho trong ngay");
  XLSX.utils.book_append_sheet(wb, sheetTon(ngay, ton), "Ton kho");
  XLSX.utils.book_append_sheet(wb, sheetHanDung(d.hd), "Han dung");
  XLSX.utils.book_append_sheet(wb, sheetPhieu(phieu, d.ten), "Phieu trong ngay");

  const dt = ca ? bangDoanhThu([ca], 1, false)
      + (ca.ghi_chu ? `<p><b>Ghi chú ca:</b> ${esc(ca.ghi_chu)}</p>` : "")
    : `<p style="color:#d32f2f"><b>Chưa chốt ca hôm nay.</b> Vào app, tab Doanh thu để nhập.</p>`;
  const tonHtml = het.length + sap.length
    ? bang(["Mã", "Hàng", "Tồn", "Tối thiểu", "Trạng thái"], [...het, ...sap].map((r) => [esc(r.ma), esc(r.ten), `${so(r.ton)} ${esc(r.dvt ?? "")}`, r.muc_toi_thieu == null ? "" : so(r.muc_toi_thieu),
        r.trang_thai === "het" ? `<b style="color:#d32f2f">Hết hàng</b>` : `<b style="color:#b26a00">Sắp hết</b>`]), [2, 3])
    : `<p style="color:#1e8e3e">Không có mặt hàng hết hoặc sắp hết.</p>`;
  const phHtml = bang(["Loại phiếu", "Đã duyệt", "Chờ duyệt", "Từ chối"],
    Object.keys(LOAI).filter((k) => dem((p) => p.loai === k)).map((k) => [esc(LOAI[k]), so(dem((p) => p.loai === k && p.trang_thai === "ok")), so(dem((p) => p.loai === k && p.trang_thai === "cho")), so(dem((p) => p.loai === k && p.trang_thai === "tuchoi"))]), [1, 2, 3]);
  const html = khungThu("#0b5d4b", "Báo cáo cuối ngày", `Ngày ${vnNgay(ngay)}`,
    `${h3("1. Doanh thu")}${dt}
${mo(`Lũy kế tháng ${thang.slice(5)}/${thang.slice(0, 4)}: <b>${tien(ct.tong)}</b> (tại quán ${tien(ct.quan)} · app ${tien(ct.app)}) · ${so(ct.don)} đơn · ${caT.length} ngày đã chốt ca.`)}
${h3("2. Kho trong ngày: nhập, dùng, hủy, trả")}${bangNXT(d.nxt)}
${h3("3. Nhập hàng trong ngày")}${bangNhap(d.phieu)}
${h3("4. Tiêu hủy và trả nhà cung cấp")}${bangHuyTra(d.dong, d.H, d.phieu)}
${h3(`5. Tồn kho cần chú ý (${het.length} hết, ${sap.length} sắp hết)`)}${tonHtml}
${h3(`6. Hạn sử dụng (${hhd.length} lô cần xử lý)`)}${bangHanDung(d.hd)}
${h3(`7. Phiếu kho trong ngày (${phieu.length})`)}${phieu.length ? phHtml : `<p style="color:#5f6b7a">Không có phiếu nào.</p>`}
${h3(`8. Nợ nhà cung cấp quá hạn hoặc tới hạn trong 3 ngày (${no ? no.length : "?"})`)}${!no ? `<p style="color:#d32f2f">Chưa tính được nợ, xem trong app: Thu chi, lời lỗ → Công nợ.</p>` : no.length
  ? bang(["Nhà cung cấp", "Số phiếu", "Hạn trả", "Còn nợ", "Tình trạng"], no.slice(0, 40).map((r) => [esc(r.ncc), esc(r.so), vnNgay(r.han), tien(r.con), r.qua ? `<b style="color:#d32f2f">Quá hạn</b>` : `<b style="color:#b26a00">Sắp tới hạn</b>`]), [3])
  : `<p style="color:#1e8e3e">Không có khoản nợ nào quá hạn hay sắp tới hạn.</p>`}
${mo("File Excel đính kèm: doanh thu tháng, kho trong ngày, tồn kho toàn bộ, hạn sử dụng, phiếu trong ngày (có công thức).")}`, "#doanh-thu");
  const ql = quanLy(d.nd);
  const sent = await guiMail(ql.map((u) => u.email!), `Báo cáo cuối ngày ${vnNgay(ngay)}: ${ca ? tien(ca.tong) + " · " + so(ca.so_don) + " đơn" : "chưa chốt ca"} · ${het.length} hết hàng${hhd.length ? " · " + hhd.length + " lô hết/sắp hết hạn" : ""}${quaHan.length ? " · " + quaHan.length + " khoản nợ quá hạn" : ""}`, html,
    [{ filename: `TucTacTea_BaoCao_${ngay}.xlsx`, content: xlsx(wb) }]);
  const push = await guiPush(ql.map((u) => u.id), {
    title: `Báo cáo ${vnNgay(ngay)}`,
    body: `${ca ? "Doanh thu " + tien(ca.tong) + " (quán " + tien(ca.tai_quan) + ", app " + tien(ca.app) + ") · " + so(ca.so_don) + " đơn" : "Chưa chốt ca"} · ${het.length} hết, ${sap.length} sắp hết${hhd.length ? ", " + hhd.length + " lô hạn dùng" : ""}`,
    url: APP + "#doanh-thu", tag: "bao-cao-" + ngay,
  });
  return json({ ngay, mail: sent, push });
}

/* ---------- Báo cáo tháng (ngày 1) và năm (1/1): luôn là kỳ vừa kết thúc ---------- */
function kyTruoc(loai: "thang" | "nam", hom = homNay()): Ky & { ma: string; nam: number } {
  const y = Number(hom.slice(0, 4)), m = Number(hom.slice(5, 7));
  if (loai === "nam") return { ma: `N${y - 1}`, nam: y - 1, ten: `năm ${y - 1}`, tu: `${y - 1}-01-01`, den: `${y - 1}-12-31` };
  const yy = m === 1 ? y - 1 : y, mm = m === 1 ? 12 : m - 1, t = `${yy}-${String(mm).padStart(2, "0")}`;
  return { ma: `T${t}`, nam: yy, ten: `tháng ${t.slice(5)}/${yy}`, tu: `${t}-01`, den: cuoiThang(yy, mm) };
}
async function baoCaoKy(loai: "thang" | "nam") {
  const k = kyTruoc(loai);
  const { error: dup } = await db.from("bao_cao_ky_da_gui").insert({ ky: k.ma });
  if (dup) return json({ ok: "da gui", ky: k.ma });
  const [d, tk] = await Promise.all([duLieuKy(k), db.from("ton_kho").select("*").order("nhom").order("ma").then(chk)]);
  const ngays = cacNgay(k.tu, k.den), ct = tongCa(d.ca);
  const wb = XLSX.utils.book_new();
  const DT = loai === "nam" ? "Doanh thu tung ngay" : "Doanh thu";
  const s1 = sheetDoanhThu(`Doanh thu Túc Tắc Tea – ${k.ten} (${vnNgay(k.tu)} – ${vnNgay(k.den)}, ${ngays.length} ngày)`, ngays, d.ca, d.ten);
  let theoThang = "";
  if (loai === "nam") {
    XLSX.utils.book_append_sheet(wb, sheetTheoThang(k.nam, DT, s1.a, s1.b), "Doanh thu theo thang");
    const rows: string[][] = [];
    for (let m = 1; m <= 12; m++) {
      const t = `${k.nam}-${String(m).padStart(2, "0")}`, c = tongCa(d.ca.filter((r) => r.ngay.startsWith(t)));
      rows.push([`Tháng ${m}`, tien(c.quan), tien(c.app), `<b>${tien(c.tong)}</b>`, so(c.don)]);
    }
    rows.push(["<b>Cả năm</b>", `<b>${tien(ct.quan)}</b>`, `<b>${tien(ct.app)}</b>`, `<b>${tien(ct.tong)}</b>`, `<b>${so(ct.don)}</b>`]);
    theoThang = h3("Doanh thu theo tháng") + bang(["Tháng", "Tại quán", "App", "Tổng", "Đơn"], rows, [1, 2, 3, 4]);
  }
  XLSX.utils.book_append_sheet(wb, s1.ws, DT);
  XLSX.utils.book_append_sheet(wb, sheetNXT(`Nhập - xuất - tồn ${k.ten} (${vnNgay(k.tu)} – ${vnNgay(k.den)})`, d.nxt), "Nhap xuat ton");
  if (loai === "nam") {
    const thang: any[] = [];
    for (let m = 1; m <= 12; m++) {
      const t = `${k.nam}-${String(m).padStart(2, "0")}`;
      const r = chk(await db.rpc("nxt", { p_tu: t + "-01", p_den: cuoiThang(k.nam, m) })) as any[];
      thang.push(...r.filter(coPS).map((x) => ({ ...x, thang: `${String(m).padStart(2, "0")}/${k.nam}` })));
    }
    XLSX.utils.book_append_sheet(wb, sheetNXT(`Kho theo từng tháng – năm ${k.nam} (chỉ mặt hàng có phát sinh)`, thang, "1"), "Kho theo thang");
  }
  XLSX.utils.book_append_sheet(wb, sheetTienNhap(d.phieu), "Tien nhap hang");
  XLSX.utils.book_append_sheet(wb, sheetDong(d.dong, d.phieu, d.H, d.ten), "Chi tiet nhap-dung-huy-tra");
  XLSX.utils.book_append_sheet(wb, sheetTon(homNay(), tk as any[]), "Ton kho hien tai");
  XLSX.utils.book_append_sheet(wb, sheetHanDung(d.hd), "Han dung");

  const ps = d.nxt.filter(coPS), T = (k2: string) => ps.reduce((s, r) => s + (Number(r[k2]) ? 1 : 0), 0);
  const tienNhap = d.phieu.filter((p) => p.loai === "NH" && p.trang_thai === "ok").reduce((s, p) => s + (Number(p.tien) || 0), 0);
  const html = khungThu("#0b5d4b", loai === "nam" ? "Báo cáo năm" : "Báo cáo tháng", `Tổng kết ${k.ten}`,
    `${mo(`Từ ${vnNgay(k.tu)} đến ${vnNgay(k.den)} · ${ngays.length} ngày · ${d.ca.length} ngày đã chốt ca.`)}
${h3("1. Doanh thu")}${bangDoanhThu(d.ca, ngays.length)}${theoThang}
${h3("2. Nhập hàng")}${bangNhap(d.phieu)}
${h3("3. Nhập - xuất - tồn")}${mo(`${ps.length} mặt hàng có phát sinh: ${T("nhap")} có nhập, ${T("dung")} có dùng, ${T("huy")} có hủy, ${T("tra")} có trả NCC.`)}${bangNXT(d.nxt)}
${h3("4. Tiêu hủy và trả nhà cung cấp")}${bangHuyTra(d.dong, d.H, d.phieu)}
${h3("5. Hạn sử dụng hiện tại")}${bangHanDung(d.hd)}
${mo("File Excel đính kèm có đủ chi tiết và công thức: doanh thu từng ngày" + (loai === "nam" ? ", doanh thu theo tháng, kho theo từng tháng" : "") + ", nhập-xuất-tồn, tiền nhập theo NCC, chi tiết từng dòng nhập/dùng/hủy/trả, tồn kho, hạn dùng.")}`, "#doanh-thu");
  const ql = quanLy(d.nd);
  const ten = loai === "nam" ? "Báo cáo năm" : "Báo cáo tháng";
  const sent = await guiMail(ql.map((u) => u.email!), `${ten} ${k.ten.replace(/^(tháng|năm) /, "")}: doanh thu ${tien(ct.tong)} · ${so(ct.don)} đơn · nhập hàng ${tien(tienNhap)}`, html,
    [{ filename: `TucTacTea_${loai === "nam" ? "BaoCaoNam_" + k.nam : "BaoCaoThang_" + k.tu.slice(0, 7)}.xlsx`, content: xlsx(wb) }]);
  const push = await guiPush(ql.map((u) => u.id), { title: `${ten} ${k.ten.replace(/^(tháng|năm) /, "")}`, body: `Doanh thu ${tien(ct.tong)} (quán ${tien(ct.quan)}, app ${tien(ct.app)}) · ${so(ct.don)} đơn`, url: APP + "#doanh-thu", tag: "bao-cao-" + k.ma });
  return json({ ky: k.ma, tu: k.tu, den: k.den, ngay: ngays.length, mail: sent, push });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  try {
    const b = await req.json().catch(() => ({}));
    if (b.khoa) return json({ khoa: (await khoaPush()).cong });
    if (b.bao_cao === "ngay") return await baoCaoNgay();
    if (b.bao_cao === "thang" || b.bao_cao === "nam") return await baoCaoKy(b.bao_cao);
    if (typeof b.id === "string") return await xuLyPhieu(b.id);
    return json({ loi: "body khong hop le" }, 400);
  } catch (e) {
    console.error(e);
    return json({ loi: String((e as any)?.message ?? e) }, 500);
  }
});
