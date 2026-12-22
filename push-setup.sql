-- แจ้งเตือนบนไอคอนแอป : วางทั้งไฟล์ใน Supabase > SQL Editor แล้วกด Run (รันซ้ำได้ ไม่ทำข้อมูลหาย)
-- ต้องสร้าง Edge Function ชื่อ push จากไฟล์ push-function.ts ด้วย ถึงจะส่งได้จริง
-- แอดมินได้แจ้งเตือนเมื่อมีรายการรอตรวจ · สมาชิกได้แจ้งเตือนเมื่อมีบิลใหม่ถึงวันเรียกเก็บ

create extension if not exists pg_net;

-- กุญแจและรหัสลับ อ่านได้เฉพาะฝั่งเซิร์ฟเวอร์ (หน้าเว็บอ่านไม่ได้)
create table if not exists public.push_config(key text primary key, value text not null);
-- เครื่องที่เปิดแจ้งเตือนไว้
create table if not exists public.push_subs(
  endpoint text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null,
  auth text not null,
  updated_at timestamptz not null default now()
);
-- รายการที่แจ้งไปแล้ว กันแจ้งซ้ำตอนแก้ไขบิล
create table if not exists public.push_log(key text primary key, at timestamptz not null default now());

alter table public.push_config enable row level security;
alter table public.push_subs enable row level security;
alter table public.push_log enable row level security;
revoke all on public.push_config, public.push_subs, public.push_log from public, anon, authenticated;
grant usage on schema public to service_role;
grant select, insert on public.push_config to service_role;
grant select, delete on public.push_subs to service_role;

insert into public.push_config(key,value) values
 ('url','https://mtteelrwglugtvblsbkx.supabase.co/functions/v1/push'),
 ('secret', replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''))
on conflict do nothing;

-- ---- หน้าเว็บเรียก: เปิด / ปิด / ทดสอบ ----
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'ต้องเข้าสู่ระบบก่อน'; end if;
  -- รับเฉพาะเซิร์ฟเวอร์แจ้งเตือนของเบราว์เซอร์จริง
  if p_endpoint !~ '^https://((fcm|android)\.googleapis\.com|jmt[0-9]+\.google\.com|web\.push\.apple\.com|([a-z0-9-]+\.)+push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)+notify\.windows\.com)/' or length(p_endpoint)>2000 then
    raise exception 'เบราว์เซอร์นี้ยังไม่รองรับ: %', coalesce(substring(p_endpoint from '^https?://([^/]{1,80})'),'?');
  end if;
  insert into public.push_subs(endpoint,user_id,p256dh,auth) values (p_endpoint,auth.uid(),p_p256dh,p_auth)
  on conflict (endpoint) do update set user_id=excluded.user_id, p256dh=excluded.p256dh, auth=excluded.auth, updated_at=now();
end $$;

create or replace function public.push_unsubscribe(p_endpoint text) returns void
language sql security definer set search_path=public as $$
  delete from public.push_subs where endpoint=p_endpoint and user_id=auth.uid();
$$;

-- ---- ภายใน: ส่งข้อความไปทุกเครื่องของผู้ใช้ที่ระบุ ----
create or replace function public.push_send(p_users uuid[], p_msg jsonb) returns void
language plpgsql security definer set search_path=public as $$
declare v_subs jsonb;
begin
  select jsonb_agg(jsonb_build_object('endpoint',endpoint,'keys',jsonb_build_object('p256dh',p256dh,'auth',auth)))
    into v_subs from public.push_subs where user_id = any(p_users);
  if v_subs is null then return; end if;
  perform net.http_post(
    url := (select value from public.push_config where key='url'),
    body := jsonb_build_object('subs',v_subs,'msg',p_msg),
    headers := jsonb_build_object('Content-Type','application/json','x-push-secret',(select value from public.push_config where key='secret')),
    timeout_milliseconds := 15000);
end $$;

create or replace function public.push_test() returns void
language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'ต้องเข้าสู่ระบบก่อน'; end if;
  perform public.push_send(array[auth.uid()], jsonb_build_object('title','เปิดแจ้งเตือนแล้ว 🏸','body','มีเรื่องใหม่เมื่อไหร่ จะขึ้นที่ไอคอนแอปแบบนี้','tag','test','url','./'));
end $$;

create or replace function public.push_num(v text) returns numeric language sql immutable as $$
  select case when v ~ '^-?[0-9]+(\.[0-9]+)?$' then v::numeric else 0 end;
$$;
create or replace function public.push_today() returns text language sql stable as $$
  select to_char(now() at time zone 'Asia/Bangkok','YYYY-MM-DD');
$$;

-- ยอดค้างของสมาชิก (คิดแบบเดียวกับหน้าเว็บ: บิลที่ถึงวันแล้ว ลบ เงินที่ยืนยันแล้ว)
create or replace function public.push_owe(p_member text) returns numeric
language sql stable security definer set search_path=public as $$
  select coalesce((select sum(public.push_num(data->'charges'->>p_member)) from public.docs
      where col='sessions' and data->'charges' ? p_member and coalesce(data->>'date','')<=public.push_today() and coalesce(data->>'void','') in ('','false')),0)
    - coalesce((select sum(public.push_num(data->>'amount')-public.push_num(data->>'toSurplus')) from public.docs
      where col='payments' and data->>'memberId'=p_member and data->>'status'='verified' and coalesce(data->>'void','') in ('','false')),0);
$$;

-- แจ้งบิลที่ถึงวันเรียกเก็บและยังไม่เคยแจ้ง (p_id = null คือดูทุกบิล)
create or replace function public.push_bills(p_id text) returns void
language plpgsql security definer set search_path=public, auth as $$
declare r record; v_user uuid; v_amt text;
begin
  for r in
    select d.id, d.data->>'title' as title, c.key as member, public.push_num(c.value) as amt
      from public.docs d cross join lateral jsonb_each_text(case when jsonb_typeof(d.data->'charges')='object' then d.data->'charges' else '{}'::jsonb end) c
     where d.col='sessions' and (p_id is null or d.id=p_id)
       and coalesce(d.data->>'date','')<=public.push_today() and coalesce(d.data->>'void','') in ('','false')
       and public.push_num(c.value)>0
       and not exists(select 1 from public.push_log l where l.key='bill:'||d.id||':'||c.key)
  loop
    insert into public.push_log(key) values ('bill:'||r.id||':'||r.member) on conflict do nothing;
    if not found then continue; end if;
    select u.id into v_user from public.docs m join auth.users u on lower(u.email)=lower(m.data->>'email')
      where m.col='members' and m.id=r.member limit 1;
    -- ไม่แจ้งคนที่สร้างบิลเอง และคนที่มีเครดิตพอจ่ายแล้ว
    if v_user is null or v_user is not distinct from auth.uid() or public.push_owe(r.member)<=0.004 then continue; end if;
    v_amt := trim_scale(round(r.amt,2))::text;
    perform public.push_send(array[v_user], jsonb_build_object('title','มีบิลใหม่ '||v_amt||' บาท',
      'body',coalesce(nullif(r.title,''),'ค่าลูก')||' · แตะเพื่อจ่ายบิล','tag','bill:'||r.id,'url','./#pay'));
  end loop;
end $$;

-- ---- ทริกเกอร์: ส่งแจ้งเตือนพลาดต้องไม่ทำให้บันทึกข้อมูลพลาด ----
create or replace function public.push_on_doc() returns trigger
language plpgsql security definer set search_path=public, auth as $$
declare v_users uuid[]; v_name text; v_amt text;
begin
  begin
    if new.col='sessions' then
      perform public.push_bills(new.id);
    elsif new.col='payments' and new.data->>'status'='pending' then
      insert into public.push_log(key) values ('pay:'||new.id) on conflict do nothing;
      if found then
        select array_agg(u.id) into v_users from auth.users u join public.admins a on lower(a.email)=lower(u.email)
          where u.id is distinct from auth.uid();
        select data->>'name' into v_name from public.docs where col='members' and id=new.data->>'memberId';
        v_amt := trim_scale(round(public.push_num(new.data->>'amount'),2))::text;
        perform public.push_send(v_users, jsonb_build_object('title','รอตรวจ: '||coalesce(v_name,'สมาชิก')||' '||v_amt||' บาท',
          'body','แตะเพื่อเปิดดูรายการรอตรวจ','tag','pay:'||new.id,'url','./#overview'));
      end if;
    end if;
  exception when others then raise warning 'push: %', sqlerrm;
  end;
  return null;
end $$;

-- บิลและรายการรอตรวจที่มีอยู่ก่อนแล้ว ถือว่าแจ้งไปแล้ว จะได้ไม่เด้งย้อนหลัง
insert into public.push_log(key)
select 'bill:'||d.id||':'||c.key from public.docs d cross join lateral jsonb_each_text(case when jsonb_typeof(d.data->'charges')='object' then d.data->'charges' else '{}'::jsonb end) c
 where d.col='sessions' and coalesce(d.data->>'date','')<=public.push_today()
union select 'pay:'||id from public.docs where col='payments'
on conflict do nothing;

drop trigger if exists push_on_doc on public.docs;
create trigger push_on_doc after insert or update on public.docs for each row execute function public.push_on_doc();

revoke all on function public.push_subscribe(text,text,text), public.push_unsubscribe(text), public.push_test(),
  public.push_send(uuid[],jsonb), public.push_owe(text), public.push_bills(text), public.push_on_doc() from public, anon, authenticated;
grant execute on function public.push_subscribe(text,text,text), public.push_unsubscribe(text), public.push_test() to authenticated;

-- ---- บิลล่วงหน้า: แจ้งตอน 9 โมงเช้า (เวลาไทย) ของวันที่ถึงกำหนด ----
create extension if not exists pg_cron;
select cron.schedule('push-bills','0 2 * * *',$$select public.push_bills(null)$$);

-- ตรวจผล: ควรเห็น "พร้อมแล้ว"
select 'พร้อมแล้ว' as "แจ้งเตือน";
