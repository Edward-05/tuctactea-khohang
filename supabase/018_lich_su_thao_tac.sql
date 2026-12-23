-- 018: Lịch sử thao tác chỉ chủ quán xem; ghi thêm đơn đặt hàng, tên Sapo, giờ báo cáo,
-- đăng nhập, xuất file và đặt lại mật khẩu. Chạy lại nhiều lần được.

drop policy if exists nk_doc on public.nhat_ky;
create policy nk_doc on public.nhat_ky for select to authenticated
  using (public.vai_tro() = 'chu');

do $$ declare t text; begin
  foreach t in array array['don_dong','don_bo','ten_sapo','cai_dat_bc'] loop
    execute format('drop trigger if exists %I on public.%I', 'nk_'||t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.ghi_nhat_ky()', 'nk_'||t, t);
  end loop;
end $$;

-- Việc không đổi dữ liệu nên trigger không bắt được: app tự báo. Người ghi luôn là người đang đăng nhập.
create or replace function public.ghi_thao_tac(p_viec text, p_chi_tiet text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Chưa đăng nhập'; end if;
  if p_viec is null or p_viec not in ('dang_nhap','xuat_excel','dat_lai_mk') then
    raise exception 'Thao tác không hợp lệ';
  end if;
  insert into public.nhat_ky (nguoi, bang, hanh_dong, ban_ghi)
  values (auth.uid(), 'thao_tac', p_viec, left(p_chi_tiet, 200));
end $$;
revoke all on function public.ghi_thao_tac(text, text) from public, anon;
grant execute on function public.ghi_thao_tac(text, text) to authenticated;
