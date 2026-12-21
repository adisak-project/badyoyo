-- ก๊วนตีแบดโยโย : วางทั้งไฟล์ใน Supabase > SQL Editor แล้วกด Run (รันซ้ำได้ ไม่ทำข้อมูลหาย)
-- แอดมิน = อีเมลของเต๋า (เพิ่มแอดมินคนอื่นได้ที่บรรทัด insert into public.admins)

create table if not exists public.docs(
  col text not null,
  id text not null,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key(col,id)
);
create table if not exists public.admins(email text primary key);

insert into public.admins(email) values ('adisak02540@gmail.com') on conflict do nothing;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.admins where lower(email)=lower(coalesce(auth.jwt()->>'email','')));
$$;

-- member id of the signed-in person (matched by email saved on the member)
create or replace function public.my_member_id() returns text
language sql stable security definer set search_path=public as $$
  select id from public.docs where col='members' and lower(data->>'email')=lower(coalesce(auth.jwt()->>'email','')) limit 1;
$$;

-- non-admin payments: slip attached and not seen before => verified, else pending
create or replace function public.guard_payment() returns trigger
language plpgsql security definer set search_path=public as $$
declare h text; r text;
begin
  new.updated_at := now();
  if new.col <> 'payments' or auth.uid() is null or public.is_admin() then return new; end if;
  -- สมาชิกทั่วไป: ห้ามบันทึกเงินสด / ห้ามยืนยันเอง
  h := coalesce(new.data->>'slipHash','');
  r := coalesce(new.data->>'slipRef','');
  if coalesce(new.data->>'slipId','') <> '' and h <> ''
     and coalesce(new.data->>'status','') = 'verified'
     and not exists(select 1 from public.docs where col in ('payments','advances') and id<>new.id
                    and (data->>'slipHash'=h or (r<>'' and data->>'slipRef'=r))) then
    new.data := new.data || jsonb_build_object('status','verified');
  else
    new.data := new.data || jsonb_build_object('status','pending');
  end if;
  new.data := new.data || jsonb_build_object('byMember',true,'method','transfer');
  return new;
end $$;
drop trigger if exists guard_payment on public.docs;
create trigger guard_payment before insert or update on public.docs for each row execute function public.guard_payment();

alter table public.docs enable row level security;
alter table public.admins enable row level security;
drop policy if exists docs_read on public.docs;
drop policy if exists docs_admin on public.docs;
drop policy if exists docs_member_pay on public.docs;
create policy docs_read on public.docs for select to authenticated using (true);
create policy docs_admin on public.docs for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy docs_member_pay on public.docs for insert to authenticated
  with check (col='payments' and data->>'memberId' = public.my_member_id());
drop policy if exists admins_read on public.admins;
create policy admins_read on public.admins for select to authenticated using (true);

-- สิทธิ์ระดับตาราง (โปรเจกต์ใหม่ของ Supabase ไม่ให้อัตโนมัติ)
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.docs to authenticated;
grant select on public.admins to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.my_member_id() to authenticated;

-- live updates
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when others then null; end $$;

-- slips storage (private, signed-in people only)
insert into storage.buckets(id,name,public) values ('slips','slips',false) on conflict (id) do nothing;
drop policy if exists slips_read on storage.objects;
drop policy if exists slips_write on storage.objects;
drop policy if exists slips_admin_delete on storage.objects;
create policy slips_read on storage.objects for select to authenticated using (bucket_id='slips');
create policy slips_write on storage.objects for insert to authenticated with check (bucket_id='slips');
create policy slips_admin_delete on storage.objects for delete to authenticated using (bucket_id='slips' and public.is_admin());

-- ข้อมูลเดิมจากเว็บใน Claude
insert into public.docs(col,id,data) values
('members','m-feem','{"name": "ฟีม", "type": "regular", "active": true, "createdAt": 1796798400001}'::jsonb),
('members','m-paaor','{"name": "ป้าอ้อ", "type": "regular", "active": true, "createdAt": 1796798400002}'::jsonb),
('members','m-tao','{"name": "เต๋า", "type": "regular", "active": true, "createdAt": 1796798400003}'::jsonb),
('members','m-naanong','{"name": "น้าหน่อง", "type": "regular", "active": true, "createdAt": 1796798400004}'::jsonb),
('members','m-pla','{"name": "ปลา", "type": "regular", "active": true, "createdAt": 1796798400005}'::jsonb),
('members','m-guide','{"name": "ไกด์", "type": "regular", "active": true, "createdAt": 1796798400006}'::jsonb),
('members','m-pisom','{"name": "พี่ส้ม", "type": "regular", "active": true, "createdAt": 1796798400007}'::jsonb),
('members','m-pimeaw','{"name": "พี่เหมียว", "type": "regular", "active": true, "createdAt": 1796798400008}'::jsonb),
('members','m-naaws','{"name": "น้าเอวเส", "type": "dropin", "active": true, "createdAt": 1796798400009}'::jsonb),
('members','m-chat','{"name": "ชัต", "type": "dropin", "active": true, "createdAt": 1796798400010}'::jsonb),
('sessions','s-adv250','{"kind": "fixed", "date": "2026-12-09", "title": "เงิน ADV คนละ 250 (เงินสำรองก๊วน)", "fixedAmount": 250, "paidBy": "pool", "attendees": ["m-feem", "m-paaor", "m-tao", "m-naanong", "m-pla", "m-guide", "m-pisom", "m-pimeaw"], "charges": {"m-feem": 250, "m-paaor": 250, "m-tao": 250, "m-naanong": 250, "m-pla": 250, "m-guide": 250, "m-pisom": 250, "m-pimeaw": 250}, "createdAt": 1796798400100}'::jsonb),
('sessions','s-tube1','{"kind": "split", "date": "2026-12-09", "title": "ซื้อลูกแบด 1 หลอด", "shuttleCount": 1, "shuttlePrice": 930, "shipping": 70, "discount": 50, "courtFee": 0, "dropinExtra": 0, "roundUp": true, "paidBy": "pool", "attendees": ["m-feem", "m-paaor", "m-tao", "m-naanong", "m-pla", "m-guide", "m-pisom", "m-pimeaw"], "charges": {"m-feem": 119, "m-paaor": 119, "m-tao": 119, "m-naanong": 119, "m-pla": 119, "m-guide": 119, "m-pisom": 119, "m-pimeaw": 119}, "createdAt": 1796798400200}'::jsonb),
('sessions','s-drop1','{"kind": "surplus", "date": "2026-12-09", "title": "ค่าลูกขาจร", "fixedAmount": 50, "paidBy": "pool", "attendees": ["m-naaws", "m-chat"], "charges": {"m-naaws": 50, "m-chat": 50}, "createdAt": 1796798400050}'::jsonb),
('payments','p-adv-m-paaor','{"memberId": "m-paaor", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-tao','{"memberId": "m-tao", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-pla','{"memberId": "m-pla", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-pisom','{"memberId": "m-pisom", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-pimeaw','{"memberId": "m-pimeaw", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-naanong','{"memberId": "m-naanong", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-adv-m-guide','{"memberId": "m-guide", "amount": 250, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-paaor','{"memberId": "m-paaor", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-tao','{"memberId": "m-tao", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-naanong','{"memberId": "m-naanong", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-guide','{"memberId": "m-guide", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-pisom','{"memberId": "m-pisom", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-tube1-m-pimeaw','{"memberId": "m-pimeaw", "amount": 119, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-drop1-m-naaws','{"memberId": "m-naaws", "amount": 50, "date": "2026-12-09", "status": "verified"}'::jsonb),
('payments','p-drop1-m-chat','{"memberId": "m-chat", "amount": 50, "date": "2026-12-09", "status": "verified"}'::jsonb),
('settings','main','{"groupName": "ก๊วนตีแบดโยโย", "adminName": "เต๋า", "payInfo": "พร้อมเพย์ ttb ชื่อบัญชี นาย อดิศักดิ์ จันทร์ดี (สแกน QR ในเว็บก๊วน)", "openingPool": 0, "openingSurplus": 50}'::jsonb)
on conflict (col,id) do nothing;


-- ตรวจผล: ควรเห็น members 10, sessions 3, payments 15, settings 1 และอีเมลแอดมิน
select col, count(*) from public.docs group by col
union all select 'admin: '||email, 1 from public.admins;

-- แอดมินดูรายชื่ออีเมลที่สมัครเข้าระบบ
create or replace function public.list_users() returns table(email text, created_at timestamptz, last_sign_in_at timestamptz)
language sql stable security definer set search_path=public, auth as $$
  select u.email::text, u.created_at, u.last_sign_in_at from auth.users u where public.is_admin() order by u.created_at desc;
$$;
grant execute on function public.list_users() to authenticated;

-- ---- สมาชิกเปลี่ยนชื่อที่แสดงของตัวเองได้ ----
create or replace function public.rename_me(new_name text) returns void
language plpgsql security definer set search_path=public as $$
declare mid text := public.my_member_id();
begin
  if mid is null then raise exception 'ยังไม่ได้ผูกบัญชีกับรายชื่อสมาชิก'; end if;
  if length(trim(new_name)) < 1 or length(trim(new_name)) > 30 then raise exception 'ชื่อยาว 1-30 ตัวอักษร'; end if;
  update public.docs set data = jsonb_set(data, '{name}', to_jsonb(trim(new_name))) where col='members' and id=mid;
end $$;
revoke all on function public.rename_me(text) from public, anon;
grant execute on function public.rename_me(text) to authenticated;

-- ---- แอดมินตั้งรหัสผ่านใหม่ให้สมาชิก ----
create or replace function public.admin_set_password(target_email text, new_password text) returns void
language plpgsql security definer set search_path=public, extensions, auth as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if length(coalesce(new_password,'')) < 6 then raise exception 'รหัสผ่านอย่างน้อย 6 ตัว'; end if;
  update auth.users set encrypted_password = extensions.crypt(new_password, extensions.gen_salt('bf')), updated_at = now()
   where lower(email) = lower(target_email);
  if not found then raise exception 'ไม่พบบัญชีนี้'; end if;
end $$;
revoke all on function public.admin_set_password(text,text) from public, anon;
grant execute on function public.admin_set_password(text,text) to authenticated;

-- ---- keep-alive: ฟังก์ชันเล็กๆ ให้ GitHub ปลุกฐานข้อมูลทุก 2 วัน ----
create or replace function public.ping() returns text language sql stable as $$ select 'ok'::text $$;
grant execute on function public.ping() to anon, authenticated;

-- ---- แอดมินเพิ่ม / ถอนแอดมินคนอื่นได้จากเว็บ ----
create or replace function public.admin_add(target_email text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if coalesce(trim(target_email),'') !~ '^[^@\s]+@[^@\s]+$' then raise exception 'อีเมลไม่ถูกต้อง'; end if;
  insert into public.admins(email) values (lower(trim(target_email))) on conflict do nothing;
end $$;
create or replace function public.admin_remove(target_email text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if lower(trim(target_email)) = lower(coalesce(auth.jwt()->>'email','')) then raise exception 'ถอนสิทธิ์ตัวเองไม่ได้'; end if;
  if (select count(*) from public.admins) <= 1 then raise exception 'ต้องมีแอดมินอย่างน้อย 1 คน'; end if;
  delete from public.admins where lower(email) = lower(trim(target_email));
end $$;
revoke all on function public.admin_add(text) from public, anon;
revoke all on function public.admin_remove(text) from public, anon;
grant execute on function public.admin_add(text) to authenticated;
grant execute on function public.admin_remove(text) to authenticated;

-- ---- แอดมินลบบัญชีผู้ใช้ (บัญชีที่สมัครเข้าระบบ) ----
-- ลบเฉพาะบัญชีล็อกอิน รายชื่อสมาชิกและประวัติการจ่ายยังอยู่ครบ แค่ยกเลิกผูกอีเมล
create or replace function public.admin_delete_user(target_email text) returns void
language plpgsql security definer set search_path=public, auth as $$
declare v_id uuid; v_em text := lower(trim(coalesce(target_email,'')));
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if v_em = lower(coalesce(auth.jwt()->>'email','')) then raise exception 'ลบบัญชีตัวเองไม่ได้'; end if;
  if exists(select 1 from public.admins where lower(email)=v_em) then raise exception 'บัญชีนี้เป็นแอดมิน ให้ถอนสิทธิ์แอดมินก่อน'; end if;
  select id into v_id from auth.users where lower(email)=v_em;
  if v_id is null then raise exception 'ไม่พบบัญชีนี้'; end if;
  -- สลิปที่คนนี้เคยอัปโหลดยังเก็บไว้ (แค่ถอดเจ้าของออก)
  begin update storage.objects set owner = null where owner = v_id; exception when others then null; end;
  update public.docs set data = jsonb_set(data, '{email}', '""'::jsonb)
   where col='members' and lower(data->>'email') = v_em;
  delete from auth.users where id = v_id;
end $$;
revoke all on function public.admin_delete_user(text) from public, anon;
grant execute on function public.admin_delete_user(text) to authenticated;
