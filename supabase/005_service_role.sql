-- 005: Edge Function thong-bao dùng service_role để đọc phiếu và ghi thong_bao_da_gui.
-- Dự án tạo với "auto-grant API" tắt nên service_role không tự có quyền trên bảng.
grant usage on schema public to service_role;
grant select on public.phieu, public.nguoi_dung, public.hang to service_role;
grant select, insert on public.thong_bao_da_gui to service_role;
