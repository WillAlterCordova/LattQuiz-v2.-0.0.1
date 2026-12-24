-- ============================================================
-- LattQuiz · Banco madre completo (una sola corrida)
-- Incluye: QuizRunner asíncrono + banco madre con calificación
-- en el servidor + semilla de 332 reactivos:
--   · Banco madre · Parcial LattQuiz (132)
--   · Aritmética básica (100)
--   · Álgebra básica (100)
-- Misma Supabase de siempre, no crear otra. Idempotente: se puede
-- correr más de una vez, no borra datos ni duplica reactivos, y
-- respeta las ediciones que hagas desde el panel.
-- OJO: no traduzcas la página de Supabase. Pega este SQL en
-- inglés tal cual; si el navegador lo traduce dará error 42601.
-- Este archivo NO se sube a Vercel: solo se corre en
-- Supabase -> SQL Editor -> Run.
-- ============================================================

-- LattQuiz · Examen Parcial con Supabase · pega esto en SQL Editor y dale Run
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null,
  group_name text default '',
  matricula text,
  role text not null default 'student' check (role in ('admin','teacher','student')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.attempts (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  student_name text not null,
  group_name text default '',
  attempt_no int not null default 1,
  status text not null default 'en_curso' check (status in ('en_curso','entregado','bloqueado')),
  score numeric, max_score numeric, pct numeric,
  topics jsonb default '{}'::jsonb,
  detail jsonb default '[]'::jsonb,
  failures jsonb default '[]'::jsonb,
  swaps_used int default 0, timeouts int default 0,
  reason text default '',
  started_at timestamptz not null default now(),
  finished_at timestamptz
);

create table if not exists public.exam_settings (
  id int primary key,
  max_attempts int not null default 2,
  per_q_seconds int not null default 45,
  swaps int not null default 3,
  max_fails int not null default 3,
  minutes int not null default 22,
  grade_mode text not null default 'highest',
  updated_at timestamptz not null default now()
);
insert into public.exam_settings (id) values (1) on conflict (id) do nothing;

create table if not exists public.exam_windows (
  id uuid primary key default gen_random_uuid(),
  group_name text not null unique,
  opens_at timestamptz not null default now(),
  closes_at timestamptz not null,
  updated_at timestamptz not null default now(),
  check (closes_at > opens_at)
);

create or replace function public.is_admin() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin' and active);
$$;
create or replace function public.is_teacher() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'teacher' and active);
$$;
create or replace function public.is_staff() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role in ('admin','teacher') and active);
$$;
create or replace function public.teacher_exists() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where role in ('admin','teacher'));
$$;
create or replace function public.staff_exists() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where role in ('admin','teacher'));
$$;
create or replace function public.exam_window_open_for(p_group text) returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.exam_windows w
    where lower(trim(w.group_name)) = lower(trim(coalesce(p_group, '')))
      and now() >= w.opens_at and now() < w.closes_at);
$$;

alter table public.profiles enable row level security;
alter table public.attempts enable row level security;
alter table public.exam_settings enable row level security;
alter table public.exam_windows enable row level security;

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_staff());
drop policy if exists profiles_insert on public.profiles;
create policy profiles_insert on public.profiles for insert to authenticated
  with check (public.is_admin() or (public.is_teacher() and role = 'student') or (id = auth.uid() and (role = 'student' or not public.staff_exists())));
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update to authenticated
  using (public.is_admin() or (public.is_teacher() and role = 'student'))
  with check (public.is_admin() or (public.is_teacher() and role = 'student'));
drop policy if exists profiles_delete on public.profiles;
create policy profiles_delete on public.profiles for delete to authenticated
  using ((public.is_admin() and id <> auth.uid()) or (public.is_teacher() and role = 'student'));

drop policy if exists attempts_select on public.attempts;
create policy attempts_select on public.attempts for select to authenticated
  using (student_id = auth.uid() or public.is_staff());
drop policy if exists attempts_insert on public.attempts;
create policy attempts_insert on public.attempts for insert to authenticated
  with check (student_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'student' and p.active)
    and public.exam_window_open_for((select p.group_name from public.profiles p where p.id = auth.uid())));
drop policy if exists attempts_update_own on public.attempts;
create policy attempts_update_own on public.attempts for update to authenticated
  using (student_id = auth.uid() and status = 'en_curso')
  with check (student_id = auth.uid());
drop policy if exists attempts_teacher_write on public.attempts;
create policy attempts_teacher_write on public.attempts for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists attempts_delete on public.attempts;
create policy attempts_delete on public.attempts for delete to authenticated
  using (public.is_staff());

drop policy if exists windows_select on public.exam_windows;
create policy windows_select on public.exam_windows for select to authenticated using (true);
drop policy if exists windows_insert on public.exam_windows;
create policy windows_insert on public.exam_windows for insert to authenticated
  with check (public.is_staff());
drop policy if exists windows_update on public.exam_windows;
create policy windows_update on public.exam_windows for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists windows_delete on public.exam_windows;
create policy windows_delete on public.exam_windows for delete to authenticated
  using (public.is_staff());

drop policy if exists settings_select on public.exam_settings;
create policy settings_select on public.exam_settings for select to authenticated using (true);
drop policy if exists settings_write on public.exam_settings;
create policy settings_write on public.exam_settings for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

grant select, insert, update, delete on public.profiles, public.attempts, public.exam_settings, public.exam_windows to authenticated;
grant execute on function public.is_admin(), public.is_teacher(), public.is_staff(), public.teacher_exists(), public.staff_exists(), public.exam_window_open_for(text) to authenticated;
-- Solicitudes de acceso por matrícula única
create extension if not exists pgcrypto;
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null,
  group_name text default '',
  matricula text,
  role text not null default 'student' check (role in ('admin','teacher','student')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.profiles add column if not exists matricula text;
-- La matrícula es única entre cuentas (sin importar mayúsculas ni espacios)
create unique index if not exists profiles_matricula_unique
  on public.profiles (lower(trim(matricula)))
  where matricula is not null and trim(matricula) <> '';

create table if not exists public.access_requests (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (char_length(trim(full_name)) between 3 and 120),
  matricula text not null check (matricula ~ '^[A-Za-z0-9._-]{3,30}$'),
  group_name text not null check (char_length(trim(group_name)) between 1 and 60),
  status text not null default 'pendiente' check (status in ('pendiente','autorizada','rechazada')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
-- Una matrícula solo puede tener una solicitud viva (pendiente o autorizada);
-- si se rechaza, el alumno puede volver a solicitarla corregida.
create unique index if not exists access_requests_matricula_unique
  on public.access_requests (lower(trim(matricula)))
  where status <> 'rechazada';

create or replace function public.is_admin() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin' and active);
$$;
create or replace function public.is_teacher() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'teacher' and active);
$$;
create or replace function public.is_staff() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role in ('admin','teacher') and active);
$$;
-- Ni siquiera se acepta la solicitud si esa matrícula ya tiene cuenta
create or replace function public.access_request_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.profiles
             where matricula is not null
               and lower(trim(matricula)) = lower(trim(new.matricula))) then
    raise exception 'Esa matrícula ya tiene una cuenta.' using errcode = 'unique_violation';
  end if;
  return new;
end;
$$;
drop trigger if exists access_requests_guard on public.access_requests;
create trigger access_requests_guard before insert on public.access_requests
  for each row execute function public.access_request_guard();
-- Estado para el alumno sin cuenta: solo devuelve el estado, ningún dato más
create or replace function public.access_request_status(p_matricula text) returns text
language sql security definer set search_path = public stable as $$
  select case
    when exists (select 1 from public.profiles
                 where matricula is not null
                   and lower(trim(matricula)) = lower(trim(coalesce(p_matricula, ''))))
      then 'autorizada'
    else coalesce((select status from public.access_requests
                   where lower(trim(matricula)) = lower(trim(coalesce(p_matricula, '')))
                   order by created_at desc limit 1), 'sin_solicitud')
  end;
$$;

alter table public.access_requests enable row level security;
-- El alumno sin cuenta solo puede ENVIAR su solicitud (queda pendiente);
-- no puede leer, cambiar ni borrar solicitudes. Solo el administrador
-- (tu cuenta principal) las revisa y autoriza; ni los docentes pueden.
drop policy if exists access_requests_insert on public.access_requests;
create policy access_requests_insert on public.access_requests for insert to anon, authenticated
  with check (status = 'pendiente' and reviewed_by is null and reviewed_at is null);
drop policy if exists access_requests_select on public.access_requests;
create policy access_requests_select on public.access_requests for select to authenticated
  using (public.is_admin());
drop policy if exists access_requests_update on public.access_requests;
create policy access_requests_update on public.access_requests for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists access_requests_delete on public.access_requests;
create policy access_requests_delete on public.access_requests for delete to authenticated
  using (public.is_admin());

grant insert on public.access_requests to anon;
grant select, insert, update, delete on public.access_requests to authenticated;
grant execute on function public.access_request_status(text) to anon, authenticated;
grant execute on function public.is_admin(), public.is_teacher(), public.is_staff() to authenticated;
-- Modo matrícula + código por grupo · máximo 2 intentos por matrícula
alter table public.exam_settings add column if not exists common_code text;
insert into public.exam_settings (id) values (1) on conflict (id) do nothing;
-- Sin código por defecto: el maestro lo define en su panel
-- (tarjeta «Acceso de alumnos»). Sin código, nadie puede entrar.
update public.exam_settings set max_attempts = 2 where id = 1;
-- El alumno sin cuenta solo puede preguntar si el código es el común;
-- la función no devuelve el código, solo ok / mal / sin_codigo.
create or replace function public.common_code_status(p_code text) returns text
language sql security definer set search_path = public stable as $$
  select case
    when not exists (select 1 from public.exam_settings where id = 1 and nullif(trim(common_code), '') is not null) then 'sin_codigo'
    when exists (select 1 from public.exam_settings where id = 1 and trim(common_code) = trim(coalesce(p_code, ''))) then 'ok'
    else 'mal'
  end;
$$;
grant execute on function public.common_code_status(text) to anon, authenticated;
-- Código propio de cada grupo. Solo el personal (docente/admin) puede
-- leerlo o cambiarlo: el alumno nunca ve los códigos, solo pregunta
-- si el que tecleó es el de su grupo (group_code_status).
create table if not exists public.group_access (
  group_name text primary key,
  access_code text,
  updated_at timestamptz not null default now()
);
alter table public.group_access add column if not exists access_code text;
alter table public.group_access add column if not exists updated_at timestamptz not null default now();
-- Los 5 grupos del ingreso, listos para ponerles su código en el panel
insert into public.group_access (group_name) values
  ('3ro Agropecuario A'), ('3ro Agropecuario B'), ('3ro Agropecuario C'),
  ('3ro Agropecuario D'), ('3ro SyGTI')
on conflict (group_name) do nothing;
alter table public.group_access enable row level security;
drop policy if exists group_access_select on public.group_access;
create policy group_access_select on public.group_access for select to authenticated
  using (public.is_staff());
drop policy if exists group_access_insert on public.group_access;
create policy group_access_insert on public.group_access for insert to authenticated
  with check (public.is_staff());
drop policy if exists group_access_update on public.group_access;
create policy group_access_update on public.group_access for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists group_access_delete on public.group_access;
create policy group_access_delete on public.group_access for delete to authenticated
  using (public.is_staff());
grant select, insert, update, delete on public.group_access to authenticated;
-- ¿El código tecleado es el de ese grupo? Si el grupo tiene código
-- propio, solo ese sirve; si no tiene, sirve el código común de
-- respaldo. Devuelve ok / mal / sin_codigo, nunca el código.
create or replace function public.group_code_status(p_group text, p_code text) returns text
language sql security definer set search_path = public stable as $$
  select case
    when exists (select 1 from public.group_access g
                  where lower(trim(g.group_name)) = lower(trim(coalesce(p_group, '')))
                    and nullif(trim(g.access_code), '') is not null)
      then case when exists (select 1 from public.group_access g
                              where lower(trim(g.group_name)) = lower(trim(coalesce(p_group, '')))
                                and trim(g.access_code) = trim(coalesce(p_code, '')))
                then 'ok' else 'mal' end
    when not exists (select 1 from public.exam_settings where id = 1 and nullif(trim(common_code), '') is not null) then 'sin_codigo'
    when exists (select 1 from public.exam_settings where id = 1 and trim(common_code) = trim(coalesce(p_code, ''))) then 'ok'
    else 'mal'
  end;
$$;
grant execute on function public.group_code_status(text, text) to anon, authenticated;
-- Igual que reset_student_password, pero validando el código del grupo
-- seleccionado (o el común de respaldo si ese grupo no tiene propio).
create or replace function public.reset_student_password(p_matricula text, p_group text, p_code text, p_new_password text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid;
begin
  if public.group_code_status(p_group, p_code) <> 'ok' then
    return false;
  end if;
  select id into v_id from public.profiles
   where role = 'student' and matricula is not null
     and lower(trim(matricula)) = lower(trim(coalesce(p_matricula, '')))
   limit 1;
  if v_id is null or char_length(coalesce(p_new_password, '')) < 6 then
    return false;
  end if;
  update auth.users
     set encrypted_password = crypt(p_new_password, gen_salt('bf')),
         updated_at = now()
   where id = v_id;
  return found;
end;
$$;
grant execute on function public.reset_student_password(text, text, text, text) to anon, authenticated;
-- Al entrar con el código vigente de su grupo, el perfil del alumno se
-- pone al día con el nombre y el grupo que seleccionó (por si antes
-- entró con el grupo escrito a mano). Solo con el código correcto de
-- ese grupo y solo para los 5 grupos del ingreso.
create or replace function public.sync_student_access(p_full_name text, p_group text, p_code text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if public.group_code_status(p_group, p_code) <> 'ok' then
    return false;
  end if;
  if lower(trim(coalesce(p_group, ''))) not in
       ('3ro agropecuario a', '3ro agropecuario b', '3ro agropecuario c',
        '3ro agropecuario d', '3ro sygti') then
    return false;
  end if;
  update public.profiles
     set full_name = coalesce(nullif(trim(p_full_name), ''), full_name),
         group_name = trim(p_group)
   where id = auth.uid() and role = 'student' and active;
  return found;
end;
$$;
grant execute on function public.sync_student_access(text, text, text) to authenticated;
-- Si el maestro cambia el código común, la cuenta que ya existía con
-- esa matrícula se adapta al código vigente (solo alumnos, y solo si
-- el código tecleado es el común actual). Así el código nuevo sirve
-- para todos, también para quien ya hizo un intento.
create or replace function public.reset_student_password(p_matricula text, p_code text, p_new_password text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid;
begin
  if not exists (select 1 from public.exam_settings where id = 1
                 and nullif(trim(common_code), '') is not null
                 and trim(common_code) = trim(coalesce(p_code, ''))) then
    return false;
  end if;
  select id into v_id from public.profiles
   where role = 'student' and matricula is not null
     and lower(trim(matricula)) = lower(trim(coalesce(p_matricula, '')))
   limit 1;
  if v_id is null or char_length(coalesce(p_new_password, '')) < 6 then
    return false;
  end if;
  update auth.users
     set encrypted_password = crypt(p_new_password, gen_salt('bf')),
         updated_at = now()
   where id = v_id;
  return found;
end;
$$;
grant execute on function public.reset_student_password(text, text, text) to anon, authenticated;
-- Solo 2 intentos por matrícula, haga lo que haga la pantalla:
-- la cuenta es única por matrícula y aquí se cuentan sus intentos.
create or replace function public.can_start_exam() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles p
                  where p.id = auth.uid() and p.role = 'student' and p.active
                    and public.exam_window_open_for(p.group_name))
     and (select count(*) from public.attempts a where a.student_id = auth.uid()) < 2;
$$;
grant execute on function public.can_start_exam() to authenticated;
drop policy if exists attempts_insert on public.attempts;
create policy attempts_insert on public.attempts for insert to authenticated
  with check (student_id = auth.uid() and public.can_start_exam());
-- Telemetría de ingreso y estadísticas de grupo · LattQuiz
create extension if not exists pgcrypto;
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null,
  group_name text default '',
  matricula text,
  role text not null default 'student' check (role in ('admin','teacher','student')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.attempts (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  student_name text not null,
  group_name text default '',
  attempt_no int not null default 1,
  status text not null default 'en_curso' check (status in ('en_curso','entregado','bloqueado')),
  score numeric, max_score numeric, pct numeric,
  topics jsonb default '{}'::jsonb,
  detail jsonb default '[]'::jsonb,
  failures jsonb default '[]'::jsonb,
  swaps_used int default 0, timeouts int default 0,
  reason text default '',
  started_at timestamptz not null default now(),
  finished_at timestamptz
);
create or replace function public.is_staff() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role in ('admin','teacher') and active);
$$;
create table if not exists public.login_events (
  id uuid primary key default gen_random_uuid(),
  matricula text default '',
  group_name text default '',
  result text not null check (result in ('ingreso_ok','codigo_incorrecto','sin_codigo','datos_incompletos','no_activado','error_ingreso')),
  detail text default '',
  created_at timestamptz not null default now()
);
create index if not exists login_events_created_idx on public.login_events (created_at desc);
alter table public.login_events enable row level security;
drop policy if exists login_events_select on public.login_events;
create policy login_events_select on public.login_events for select to authenticated
  using (public.is_staff());
grant select on public.login_events to authenticated;
create or replace function public.log_access_event(p_matricula text, p_group text, p_result text, p_detail text default '')
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_result not in ('ingreso_ok','codigo_incorrecto','sin_codigo','datos_incompletos','no_activado','error_ingreso') then return; end if;
  if coalesce(trim(p_matricula), '') <> '' and trim(p_matricula) !~ '^[A-Za-z0-9._-]{3,30}$' then return; end if;
  if coalesce(trim(p_group), '') <> '' and trim(p_group) not in ('3ro Agropecuario A','3ro Agropecuario B','3ro Agropecuario C','3ro Agropecuario D','3ro SyGTI') then return; end if;
  insert into public.login_events (matricula, group_name, result, detail)
  values (left(trim(coalesce(p_matricula, '')), 60), left(trim(coalesce(p_group, '')), 60), p_result, left(coalesce(p_detail, ''), 200));
end;
$$;
grant execute on function public.log_access_event(text, text, text, text) to anon, authenticated;
create or replace function public.student_group_stats(p_group text)
returns jsonb language plpgsql security definer set search_path = public stable as $$
declare v jsonb;
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and active and (role in ('admin','teacher') or group_name = p_group)) then return null; end if;
  select jsonb_build_object(
    'group', jsonb_build_object(
      'group_name', p_group,
      'students', (select count(*) from public.profiles where role = 'student' and group_name = p_group),
      'attempts', (select count(*) from public.attempts where group_name = p_group),
      'delivered', (select count(*) from public.attempts where group_name = p_group and status = 'entregado'),
      'blocked', (select count(*) from public.attempts where group_name = p_group and status = 'bloqueado'),
      'avg_pct', (select round(avg(pct), 1) from public.attempts where group_name = p_group and status = 'entregado' and pct is not null),
      'median_pct', (select round((percentile_cont(0.5) within group (order by pct))::numeric, 1) from public.attempts where group_name = p_group and status = 'entregado' and pct is not null)
    ),
    'overall', jsonb_build_object(
      'students', (select count(*) from public.profiles where role = 'student'),
      'attempts', (select count(*) from public.attempts),
      'delivered', (select count(*) from public.attempts where status = 'entregado'),
      'blocked', (select count(*) from public.attempts where status = 'bloqueado'),
      'avg_pct', (select round(avg(pct), 1) from public.attempts where status = 'entregado' and pct is not null),
      'median_pct', (select round((percentile_cont(0.5) within group (order by pct))::numeric, 1) from public.attempts where status = 'entregado' and pct is not null)
    ),
    'groups', coalesce((select jsonb_agg(x order by x->>'group_name') from (
      select jsonb_build_object(
        'group_name', g.group_name,
        'students', (select count(*) from public.profiles p where p.role = 'student' and p.group_name = g.group_name),
        'attempts', (select count(*) from public.attempts a where a.group_name = g.group_name),
        'delivered', (select count(*) from public.attempts a where a.group_name = g.group_name and a.status = 'entregado'),
        'avg_pct', (select round(avg(a.pct), 1) from public.attempts a where a.group_name = g.group_name and a.status = 'entregado' and a.pct is not null)
      ) as x
      from (select distinct group_name from public.profiles where role = 'student' and coalesce(trim(group_name), '') <> ''
            union select distinct group_name from public.attempts where coalesce(trim(group_name), '') <> '') g
    ) s), '[]'::jsonb),
    'group_topics', coalesce((select jsonb_object_agg(topic, jsonb_build_object('ok', ok, 'total', total)) from (
      select e.key as topic, sum((e.value->>'ok')::numeric) as ok, sum((e.value->>'total')::numeric) as total
      from public.attempts a cross join lateral jsonb_each(coalesce(a.topics, '{}'::jsonb)) e
      where a.group_name = p_group and a.status = 'entregado' group by e.key) t), '{}'::jsonb),
    'overall_topics', coalesce((select jsonb_object_agg(topic, jsonb_build_object('ok', ok, 'total', total)) from (
      select e.key as topic, sum((e.value->>'ok')::numeric) as ok, sum((e.value->>'total')::numeric) as total
      from public.attempts a cross join lateral jsonb_each(coalesce(a.topics, '{}'::jsonb)) e
      where a.status = 'entregado' group by e.key) t), '{}'::jsonb)
  ) into v;
  return v;
end;
$$;
grant execute on function public.student_group_stats(text) to authenticated;
grant execute on function public.is_staff() to authenticated;
-- LattQuiz · QuizRunner Fase 1 asíncrona · pega esto en SQL Editor y dale Run
-- Misma Supabase de siempre, no crear otra. Idempotente: no borra datos.
-- OJO: no traduzcas la página de Supabase. Pega este SQL en inglés tal cual;
-- si el navegador lo traduce (public, grant, authenticated) dará error 42601.
create extension if not exists pgcrypto;

-- Configuración QuizRunner de la prueba activa
alter table public.exam_settings add column if not exists quiz_mode text not null default 'CLASICO';
alter table public.exam_settings add column if not exists question_count int not null default 25;
alter table public.exam_settings add column if not exists feedback_mode text not null default 'none';
alter table public.exam_settings add column if not exists shuffle_options boolean not null default true;
alter table public.exam_settings add column if not exists opens_at timestamptz;
alter table public.exam_settings add column if not exists closes_at timestamptz;
alter table public.exam_settings add column if not exists formula_enabled boolean not null default true;
alter table public.exam_settings add column if not exists formula_sheet text default '';
alter table public.exam_settings add column if not exists calculator_enabled boolean not null default true;
alter table public.exam_settings add column if not exists daily_enabled boolean not null default true;
alter table public.exam_settings add column if not exists wildcards_enabled boolean not null default true;
alter table public.exam_settings add column if not exists wildcard_fifty boolean not null default true;
alter table public.exam_settings add column if not exists wildcard_freeze boolean not null default true;
alter table public.exam_settings add column if not exists wildcard_second boolean not null default true;
alter table public.exam_settings add column if not exists encouragement text default '';
alter table public.exam_settings add column if not exists exemption_message text default '';
alter table public.exam_settings add column if not exists active_bank_id uuid;
alter table public.exam_settings add column if not exists cima_questions int not null default 15;
alter table public.exam_settings add column if not exists mapa_per_node int not null default 3;
insert into public.exam_settings (id) values (1) on conflict (id) do nothing;
update public.exam_settings set max_attempts = 2 where id = 1;

-- Modo y tiempos en los intentos de la prueba principal
alter table public.attempts add column if not exists mode text not null default 'CLASICO';
alter table public.attempts add column if not exists altitude numeric default 0;
alter table public.attempts add column if not exists total_time_ms bigint default 0;

-- Biblioteca central de reactivos
create table if not exists public.library_banks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  subject text default '',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.library_questions (
  id uuid primary key default gen_random_uuid(),
  bank_id uuid references public.library_banks(id) on delete cascade,
  qtype text not null default 'MULTIPLE_CHOICE' check (qtype in ('MULTIPLE_CHOICE','TRUE_FALSE','SHORT_ANSWER')),
  subject text default '', topic text default '', subtopic text default '', unit text default '',
  question text not null,
  options jsonb not null default '[]'::jsonb,
  correct_index int,
  correct_text text default '',
  points numeric not null default 1,
  difficulty text not null default 'MEDIUM' check (difficulty in ('EASY','MEDIUM','HARD')),
  timer_seconds int,
  feedback text default '',
  prerequisite text default '',
  content_hash text default '',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists library_questions_bank_idx on public.library_questions (bank_id);
create index if not exists library_questions_hash_idx on public.library_questions (content_hash);

-- Misiones asíncronas (A la Cima, Red Estelar, exención): no gastan intentos
create table if not exists public.quiz_runs (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  student_name text not null, group_name text default '',
  mode text not null check (mode in ('A_LA_CIMA','MAPA_TEMATICO','EXENCION','DIARIA')),
  status text not null default 'entregado',
  score numeric default 0, max_score numeric default 0, pct numeric,
  altitude numeric default 0, total_time_ms bigint default 0,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index if not exists quiz_runs_mode_idx on public.quiz_runs (mode, altitude desc, total_time_ms asc);

-- Misión diaria: un intento por día, acertar otorga comodín
create table if not exists public.daily_missions (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles(id) on delete cascade,
  mission_date date not null,
  question_ref text default '',
  answered boolean not null default false,
  correct boolean not null default false,
  wildcard_granted text default '',
  created_at timestamptz not null default now(),
  unique (student_id, mission_date)
);

-- Comodines ganados (además del comodín base de cada prueba)
create table if not exists public.student_wildcards (
  student_id uuid primary key references public.profiles(id) on delete cascade,
  fifty int not null default 0, freeze_time int not null default 0, second_chance int not null default 0,
  updated_at timestamptz not null default now()
);
-- freeze es palabra reservada en Postgres (error 42601): la columna se llama freeze_time.
alter table public.student_wildcards add column if not exists freeze_time int not null default 0;
update public.daily_missions set wildcard_granted = 'freeze_time' where wildcard_granted = 'freeze';

-- Exenciones con leyenda personalizable
create table if not exists public.exemptions (
  id uuid primary key default gen_random_uuid(),
  student_id uuid references public.profiles(id) on delete cascade,
  matricula text default '',
  message text default '',
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists exemptions_matricula_idx on public.exemptions (lower(trim(matricula)));

create or replace function public.is_staff() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role in ('admin','teacher') and active);
$$;

-- Tabla de lugares A la Cima: altitud y, en empate, menor tiempo total
create or replace function public.cima_leaderboard(p_limit int default 20)
returns table (student_name text, group_name text, altitude numeric, pct numeric, total_time_ms bigint, created_at timestamptz)
language sql security definer set search_path = public stable as $$
  select r.student_name, r.group_name, r.altitude, r.pct, r.total_time_ms, r.created_at
  from public.quiz_runs r
  where r.mode = 'A_LA_CIMA' and r.status = 'entregado'
  order by r.altitude desc, r.total_time_ms asc, r.created_at asc
  limit greatest(1, least(coalesce(p_limit, 20), 100));
$$;

alter table public.library_banks enable row level security;
alter table public.library_questions enable row level security;
alter table public.quiz_runs enable row level security;
alter table public.daily_missions enable row level security;
alter table public.student_wildcards enable row level security;
alter table public.exemptions enable row level security;

drop policy if exists library_banks_select on public.library_banks;
create policy library_banks_select on public.library_banks for select to authenticated using (true);
drop policy if exists library_banks_write on public.library_banks;
create policy library_banks_write on public.library_banks for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists library_questions_select on public.library_questions;
create policy library_questions_select on public.library_questions for select to authenticated using (public.is_staff());
drop policy if exists library_questions_write on public.library_questions;
create policy library_questions_write on public.library_questions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

drop policy if exists quiz_runs_select on public.quiz_runs;
create policy quiz_runs_select on public.quiz_runs for select to authenticated
  using (student_id = auth.uid() or public.is_staff());
drop policy if exists quiz_runs_insert on public.quiz_runs;
create policy quiz_runs_insert on public.quiz_runs for insert to authenticated
  with check (public.is_staff());
drop policy if exists quiz_runs_update on public.quiz_runs;
create policy quiz_runs_update on public.quiz_runs for update to authenticated
  using (public.is_staff()) with check (public.is_staff());
drop policy if exists quiz_runs_delete on public.quiz_runs;
create policy quiz_runs_delete on public.quiz_runs for delete to authenticated
  using (public.is_staff());

drop policy if exists daily_missions_select on public.daily_missions;
create policy daily_missions_select on public.daily_missions for select to authenticated
  using (student_id = auth.uid() or public.is_staff());
drop policy if exists daily_missions_insert on public.daily_missions;
create policy daily_missions_insert on public.daily_missions for insert to authenticated
  with check (public.is_staff());
drop policy if exists daily_missions_update on public.daily_missions;
create policy daily_missions_update on public.daily_missions for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

drop policy if exists student_wildcards_select on public.student_wildcards;
create policy student_wildcards_select on public.student_wildcards for select to authenticated
  using (student_id = auth.uid() or public.is_staff());
drop policy if exists student_wildcards_insert on public.student_wildcards;
create policy student_wildcards_insert on public.student_wildcards for insert to authenticated
  with check (public.is_staff());
drop policy if exists student_wildcards_update on public.student_wildcards;
create policy student_wildcards_update on public.student_wildcards for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

drop policy if exists exemptions_select on public.exemptions;
create policy exemptions_select on public.exemptions for select to authenticated
  using (public.is_staff() or student_id = auth.uid()
    or (trim(coalesce(matricula,'')) <> '' and lower(trim(matricula)) = lower(trim(coalesce((select p.matricula from public.profiles p where p.id = auth.uid()), '')))));
drop policy if exists exemptions_write on public.exemptions;
create policy exemptions_write on public.exemptions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

grant select, insert, update, delete on public.library_banks, public.library_questions,
  public.quiz_runs, public.daily_missions, public.student_wildcards, public.exemptions to authenticated;

-- Seguridad QuizRunner + banco madre: el alumno nunca recibe la respuesta
-- correcta ni una huella de la correcta; el servidor califica (ver abajo).
drop function if exists public.student_library_questions();
create or replace function public.student_library_questions()
returns table (id uuid, bank_id uuid, qtype text, subject text, topic text,
  subtopic text, unit text, question text, options jsonb, points numeric,
  difficulty text, timer_seconds int, prerequisite text)
language sql security definer set search_path = public stable as $$
  select q.id, q.bank_id, q.qtype, q.subject, q.topic, q.subtopic, q.unit,
    q.question, q.options, q.points, q.difficulty, q.timer_seconds, q.prerequisite
  from public.library_questions q where public.is_staff();
$$;
create or replace function public.record_quiz_run(
  p_mode text, p_score numeric, p_max numeric, p_altitude numeric,
  p_total_time_ms bigint, p_detail jsonb)
returns uuid
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: el puntaje ahora lo calcula el servidor'; end;
$$;
create or replace function public.complete_daily_mission(
  p_date date, p_ref text, p_correct boolean)
returns text
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: la misión diaria ahora la califica el servidor'; end;
$$;
create or replace function public.consume_wildcards(
  p_fifty int, p_freeze_time int, p_second int)
returns void
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: los comodines ahora los cuenta el servidor'; end;
$$;
grant execute on function public.student_library_questions(),
  public.record_quiz_run(text,numeric,numeric,numeric,bigint,jsonb),
  public.complete_daily_mission(date,text,boolean),
  public.consume_wildcards(int,int,int) to authenticated;
grant execute on function public.is_staff(), public.cima_leaderboard(int) to authenticated;
-- LattQuiz · Banco madre y calificación en el servidor
-- Misma Supabase de siempre. Idempotente: se puede correr más de una vez, no borra datos.
-- OJO: no traduzcas la página de Supabase. Pega este SQL en inglés tal cual;
-- si el navegador lo traduce (public, grant, authenticated) dará error 42601.
-- Las preguntas viajan al alumno SIN respuesta correcta y SIN huella (hash):
-- el servidor elige las preguntas, califica cada respuesta y calcula el puntaje.

alter table public.library_banks add column if not exists slug text;
create unique index if not exists library_banks_slug_uidx on public.library_banks (slug) where slug is not null;
alter table public.library_questions add column if not exists source_key text;
create unique index if not exists library_questions_source_uidx on public.library_questions (bank_id, source_key) where source_key is not null;
alter table public.attempts add column if not exists bank_id uuid;
alter table public.attempts add column if not exists question_ids jsonb not null default '[]'::jsonb;
alter table public.attempts add column if not exists wildcards_used jsonb not null default '{}'::jsonb;
alter table public.quiz_runs add column if not exists bank_id uuid;
alter table public.quiz_runs add column if not exists question_ids jsonb not null default '[]'::jsonb;
alter table public.daily_missions add column if not exists question_id uuid;
alter table public.daily_missions add column if not exists run_id uuid;

create table if not exists public.quiz_answers (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid references public.attempts(id) on delete cascade,
  run_id uuid references public.quiz_runs(id) on delete cascade,
  question_id uuid references public.library_questions(id) on delete set null,
  answer_text text,
  correct boolean,
  earned numeric,
  points numeric not null default 1,
  tries int not null default 0,
  second_armed boolean not null default false,
  fifty_used boolean not null default false,
  timed_out boolean not null default false,
  answered_at timestamptz,
  created_at timestamptz not null default now(),
  check ((attempt_id is null) <> (run_id is null))
);
create unique index if not exists quiz_answers_attempt_q_uidx on public.quiz_answers (attempt_id, question_id) where attempt_id is not null;
create unique index if not exists quiz_answers_run_q_uidx on public.quiz_answers (run_id, question_id) where run_id is not null;
alter table public.quiz_answers enable row level security;
drop policy if exists quiz_answers_staff on public.quiz_answers;
create policy quiz_answers_staff on public.quiz_answers for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
grant select, insert, update, delete on public.quiz_answers to authenticated;

-- El alumno ya no lee la tabla de intentos directamente (el detalle guarda la
-- respuesta correcta para el docente): usa student_attempts(), que la oculta
-- hasta agotar sus 2 intentos. Tampoco inserta ni actualiza intentos a mano:
-- solo las funciones del servidor crean y califican intentos.
drop policy if exists attempts_select on public.attempts;
create policy attempts_select on public.attempts for select to authenticated
  using (public.is_staff());
drop policy if exists attempts_insert on public.attempts;
create policy attempts_insert on public.attempts for insert to authenticated
  with check (public.is_staff());
drop policy if exists attempts_update_own on public.attempts;

create or replace function public.lattquiz_norm(p_text text) returns text
language sql immutable as $$
  select lower(regexp_replace(regexp_replace(translate(coalesce(p_text, ''),
    'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun'), '\s+', ' ', 'g'), '^\s+|\s+$', '', 'g'));
$$;

create or replace function public.lattquiz_correct_text(q public.library_questions) returns text
language sql immutable as $$
  select case when q.qtype = 'SHORT_ANSWER'
    then split_part(coalesce(q.correct_text, ''), '|', 1)
    else coalesce(q.options ->> coalesce(q.correct_index, -1), '') end;
$$;

create or replace function public.lattquiz_is_correct(q public.library_questions, p_answer text) returns boolean
language sql immutable as $$
  select case
    when p_answer is null or trim(p_answer) = '' then false
    when q.qtype = 'SHORT_ANSWER' then exists (
      select 1 from unnest(string_to_array(coalesce(q.correct_text, ''), '|')) as alt
      where public.lattquiz_norm(alt) = public.lattquiz_norm(p_answer))
    else public.lattquiz_norm(p_answer) = public.lattquiz_norm(public.lattquiz_correct_text(q))
  end;
$$;

-- Pregunta tal como la recibe el alumno: sin correcta, sin huella, sin retroalimentación.
create or replace function public.lattquiz_question_json(q public.library_questions) returns jsonb
language sql immutable as $$
  select jsonb_build_object(
    'id', q.id, 'bank_id', q.bank_id, 'qtype', q.qtype,
    'subject', coalesce(q.subject, ''), 'topic', coalesce(q.topic, ''),
    'subtopic', coalesce(q.subtopic, ''), 'unit', coalesce(q.unit, ''),
    'question', q.question, 'options', coalesce(q.options, '[]'::jsonb),
    'points', q.points, 'difficulty', q.difficulty,
    'timer_seconds', q.timer_seconds, 'prerequisite', coalesce(q.prerequisite, ''));
$$;

create or replace function public.lattquiz_active_bank_id() returns uuid
language sql security definer set search_path = public stable as $$
  select coalesce(
    (select b.id from public.exam_settings s join public.library_banks b on b.id = s.active_bank_id
      where s.id = 1 and exists (select 1 from public.library_questions q where q.bank_id = b.id)),
    (select b.id from public.library_banks b where b.slug = 'banco-madre-parcial'
      and exists (select 1 from public.library_questions q where q.bank_id = b.id)),
    (select b.id from public.library_banks b
      where exists (select 1 from public.library_questions q where q.bank_id = b.id)
      order by b.created_at asc limit 1));
$$;

create or replace function public.student_bank_summary() returns jsonb
language plpgsql security definer set search_path = public stable as $$
declare v_active uuid := public.lattquiz_active_bank_id();
begin
  if auth.uid() is null then raise exception 'Sesión requerida'; end if;
  return jsonb_build_object(
    'active_bank_id', v_active,
    'active_count', (select count(*) from public.library_questions where bank_id = v_active),
    'banks', coalesce((select jsonb_agg(jsonb_build_object(
        'id', b.id, 'name', b.name, 'slug', b.slug,
        'count', (select count(*) from public.library_questions q where q.bank_id = b.id))
        order by b.created_at)
      from public.library_banks b), '[]'::jsonb));
end $$;

-- Banco para el alumno: sin respuesta correcta ni huella de la correcta.
drop function if exists public.student_library_questions();
create or replace function public.student_library_questions()
returns table (id uuid, bank_id uuid, qtype text, subject text, topic text,
  subtopic text, unit text, question text, options jsonb, points numeric,
  difficulty text, timer_seconds int, prerequisite text)
language sql security definer set search_path = public stable as $$
  select q.id, q.bank_id, q.qtype, q.subject, q.topic, q.subtopic, q.unit,
    q.question, q.options, q.points, q.difficulty, q.timer_seconds, q.prerequisite
  from public.library_questions q
  where q.bank_id = public.lattquiz_active_bank_id() and public.is_staff();
$$;

create or replace function public.lattquiz_profile() returns public.profiles
language plpgsql security definer set search_path = public stable as $$
declare v_p public.profiles;
begin
  select * into v_p from public.profiles where id = auth.uid();
  if not found or v_p.role <> 'student' or not v_p.active then
    raise exception 'Solo un alumno activo puede presentar la prueba';
  end if;
  return v_p;
end $$;

create or replace function public.lattquiz_is_exempt(p_student uuid, p_matricula text) returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.exemptions e where e.active
    and (e.student_id = p_student
      or (trim(coalesce(e.matricula, '')) <> ''
        and lower(trim(e.matricula)) = lower(trim(coalesce(p_matricula, ''))))));
$$;

-- Inicia la prueba principal en el servidor: valida ventana, horario, exención
-- y máximo 2 intentos; elige las preguntas del banco activo y las devuelve
-- sin respuestas. El intento queda registrado como en_curso.
create or replace function public.start_exam_attempt() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_s public.exam_settings;
  v_bank uuid := public.lattquiz_active_bank_id();
  v_count int; v_used int; v_attempt uuid; v_questions jsonb; v_ids jsonb;
begin
  select * into v_s from public.exam_settings where id = 1;
  perform pg_advisory_xact_lock(hashtext('lattquiz-exam-' || v_p.id::text));
  if public.lattquiz_is_exempt(v_p.id, v_p.matricula) then
    raise exception 'Alumno exento: responde la pregunta placebo';
  end if;
  if v_s.opens_at is not null and now() < v_s.opens_at then
    raise exception 'La prueba todavía no abre';
  end if;
  if v_s.closes_at is not null and now() >= v_s.closes_at then
    raise exception 'La prueba ya cerró';
  end if;
  if not public.exam_window_open_for(v_p.group_name) then
    raise exception 'La ventana de tu grupo está cerrada';
  end if;
  select count(*) into v_used from public.attempts where student_id = v_p.id;
  if v_used >= 2 then raise exception 'Ya usaste tus 2 intentos'; end if;
  if v_bank is null then raise exception 'El banco madre aún no está activado'; end if;
  select count(*) into v_count from public.library_questions where bank_id = v_bank;
  if v_count < 5 then raise exception 'El banco activo tiene muy pocas preguntas'; end if;
  with picked as (
    select q.id, row_number() over (partition by coalesce(q.topic, '') order by random()) as rn
    from public.library_questions q where q.bank_id = v_bank
  ), chosen as (
    select id, random() as ord from picked order by rn asc, random()
    limit least(greatest(coalesce(v_s.question_count, 25), 1), v_count)
  )
  select jsonb_agg(public.lattquiz_question_json(q) order by c.ord),
         jsonb_agg(q.id order by c.ord)
    into v_questions, v_ids
    from chosen c join public.library_questions q on q.id = c.id;
  insert into public.attempts (student_id, student_name, group_name, attempt_no,
      status, mode, bank_id, question_ids, detail)
    values (v_p.id, v_p.full_name, v_p.group_name, v_used + 1, 'en_curso',
      coalesce(v_s.quiz_mode, 'CLASICO'), v_bank, v_ids, '[]'::jsonb)
    returning id into v_attempt;
  return jsonb_build_object('attempt_id', v_attempt, 'attempt_no', v_used + 1,
    'mode', coalesce(v_s.quiz_mode, 'CLASICO'), 'bank_id', v_bank,
    'questions', coalesce(v_questions, '[]'::jsonb));
end $$;

-- Califica UNA respuesta de la prueba en el servidor. La respuesta queda
-- comprometida: no se puede volver a calificar salvo con segunda oportunidad
-- armada antes de responder. Sin retroalimentación instantánea no se revela
-- si fue correcta hasta entregar.
create or replace function public.grade_exam_answer(
  p_attempt_id uuid, p_question_id uuid, p_answer text,
  p_timed_out boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_a public.attempts; v_q public.library_questions; v_row public.quiz_answers;
  v_s public.exam_settings; v_ok boolean; v_reveal boolean;
begin
  select * into v_a from public.attempts where id = p_attempt_id for update;
  if not found or v_a.student_id <> v_p.id then raise exception 'Intento no encontrado'; end if;
  if v_a.status <> 'en_curso' then raise exception 'Este intento ya se entregó'; end if;
  if not (v_a.question_ids @> jsonb_build_array(p_question_id)) then
    raise exception 'Esa pregunta no es de tu intento';
  end if;
  select * into v_q from public.library_questions where id = p_question_id;
  if not found then raise exception 'Pregunta no encontrada'; end if;
  select * into v_row from public.quiz_answers
    where attempt_id = p_attempt_id and question_id = p_question_id for update;
  if found and v_row.tries >= 1 then
    if not (v_row.second_armed and v_row.tries = 1 and coalesce(v_row.correct, false) = false) then
      raise exception 'Esa pregunta ya quedó respondida';
    end if;
  end if;
  v_ok := public.lattquiz_is_correct(v_q, p_answer);
  insert into public.quiz_answers (attempt_id, question_id, answer_text, correct,
      earned, points, tries, timed_out, answered_at)
    values (p_attempt_id, p_question_id, p_answer, v_ok,
      case when v_ok then v_q.points else 0 end, v_q.points, 1,
      coalesce(p_timed_out, false), now())
    on conflict (attempt_id, question_id) where attempt_id is not null do update
      set answer_text = excluded.answer_text, correct = excluded.correct,
          earned = excluded.earned, points = excluded.points,
          tries = public.quiz_answers.tries + 1,
          timed_out = excluded.timed_out, answered_at = now()
    returning * into v_row;
  select * into v_s from public.exam_settings where id = 1;
  v_reveal := coalesce(v_s.feedback_mode, 'none') = 'instant' or v_row.second_armed;
  return jsonb_build_object('graded', true, 'tries', v_row.tries,
    'correct', case when v_reveal then v_ok else null end,
    'earned', case when v_reveal then v_row.earned else null end,
    'points', v_q.points,
    'feedback', case when v_reveal then coalesce(v_q.feedback, '') else '' end,
    'correct_text', case when v_reveal and not v_ok
      then public.lattquiz_correct_text(v_q) else null end);
end $$;

-- Comodines de la prueba contados en el servidor (base + ganados).
create or replace function public.use_exam_wildcard(
  p_attempt_id uuid, p_kind text, p_question_id uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_a public.attempts; v_s public.exam_settings; v_q public.library_questions;
  v_col text; v_enabled boolean; v_used int; v_earned int := 0; v_eliminated jsonb := '[]'::jsonb;
begin
  if p_kind not in ('fifty', 'freeze', 'second') then raise exception 'Comodín no válido'; end if;
  select * into v_a from public.attempts where id = p_attempt_id for update;
  if not found or v_a.student_id <> v_p.id then raise exception 'Intento no encontrado'; end if;
  if v_a.status <> 'en_curso' then raise exception 'Este intento ya se entregó'; end if;
  select * into v_s from public.exam_settings where id = 1;
  v_enabled := coalesce(v_s.wildcards_enabled, true) and case p_kind
    when 'fifty' then coalesce(v_s.wildcard_fifty, true)
    when 'freeze' then coalesce(v_s.wildcard_freeze, true)
    else coalesce(v_s.wildcard_second, true) end;
  if not v_enabled then raise exception 'Ese comodín está desactivado'; end if;
  v_col := case p_kind when 'fifty' then 'fifty' when 'freeze' then 'freeze_time' else 'second_chance' end;
  select coalesce(case v_col when 'fifty' then fifty when 'freeze_time' then freeze_time
      else second_chance end, 0) into v_earned
    from public.student_wildcards where student_id = v_p.id for update;
  v_used := coalesce((v_a.wildcards_used ->> p_kind)::int, 0);
  if v_used >= 1 + coalesce(v_earned, 0) then raise exception 'Ya no te quedan comodines de ese tipo'; end if;
  if p_kind in ('fifty', 'second') then
    if p_question_id is null or not (v_a.question_ids @> jsonb_build_array(p_question_id)) then
      raise exception 'Esa pregunta no es de tu intento';
    end if;
    select * into v_q from public.library_questions where id = p_question_id;
    if p_kind = 'fifty' and v_q.qtype <> 'MULTIPLE_CHOICE' then
      raise exception 'El 50/50 solo sirve en opción múltiple';
    end if;
    if exists (select 1 from public.quiz_answers
        where attempt_id = p_attempt_id and question_id = p_question_id and tries >= 1) then
      raise exception 'Esa pregunta ya quedó respondida';
    end if;
  end if;
  update public.attempts
    set wildcards_used = jsonb_set(coalesce(wildcards_used, '{}'::jsonb),
      array[p_kind], to_jsonb(v_used + 1))
    where id = p_attempt_id;
  if v_used >= 1 then
    update public.student_wildcards set
      fifty = case when v_col = 'fifty' then greatest(fifty - 1, 0) else fifty end,
      freeze_time = case when v_col = 'freeze_time' then greatest(freeze_time - 1, 0) else freeze_time end,
      second_chance = case when v_col = 'second_chance' then greatest(second_chance - 1, 0) else second_chance end,
      updated_at = now()
    where student_id = v_p.id;
  end if;
  if p_kind = 'fifty' then
    select coalesce(jsonb_agg(opt), '[]'::jsonb) into v_eliminated from (
      select opt from jsonb_array_elements_text(coalesce(v_q.options, '[]'::jsonb)) as opt
      where public.lattquiz_norm(opt) <> public.lattquiz_norm(public.lattquiz_correct_text(v_q))
      order by random() limit 2) wrong;
    insert into public.quiz_answers (attempt_id, question_id, points, fifty_used)
      values (p_attempt_id, p_question_id, v_q.points, true)
      on conflict (attempt_id, question_id) where attempt_id is not null
      do update set fifty_used = true;
  elsif p_kind = 'second' then
    insert into public.quiz_answers (attempt_id, question_id, points, second_armed)
      values (p_attempt_id, p_question_id, v_q.points, true)
      on conflict (attempt_id, question_id) where attempt_id is not null
      do update set second_armed = true;
  end if;
  return jsonb_build_object('ok', true, 'kind', p_kind,
    'used', v_used + 1, 'eliminated', v_eliminated);
end $$;

-- Cambio de pregunta en el servidor: reemplazo al azar del mismo tema.
create or replace function public.swap_exam_question(
  p_attempt_id uuid, p_question_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_a public.attempts; v_s public.exam_settings; v_q public.library_questions;
  v_new public.library_questions; v_ids jsonb;
begin
  select * into v_a from public.attempts where id = p_attempt_id for update;
  if not found or v_a.student_id <> v_p.id then raise exception 'Intento no encontrado'; end if;
  if v_a.status <> 'en_curso' then raise exception 'Este intento ya se entregó'; end if;
  select * into v_s from public.exam_settings where id = 1;
  if coalesce(v_a.swaps_used, 0) >= coalesce(v_s.swaps, 3) then
    raise exception 'Ya no te quedan cambios de pregunta';
  end if;
  if not (v_a.question_ids @> jsonb_build_array(p_question_id)) then
    raise exception 'Esa pregunta no es de tu intento';
  end if;
  if exists (select 1 from public.quiz_answers
      where attempt_id = p_attempt_id and question_id = p_question_id and tries >= 1) then
    raise exception 'Esa pregunta ya quedó respondida';
  end if;
  select * into v_q from public.library_questions where id = p_question_id;
  select * into v_new from public.library_questions q
    where q.bank_id = v_a.bank_id and coalesce(q.topic, '') = coalesce(v_q.topic, '')
      and not (v_a.question_ids @> jsonb_build_array(q.id))
    order by random() limit 1;
  if not found then
    select * into v_new from public.library_questions q
      where q.bank_id = v_a.bank_id and not (v_a.question_ids @> jsonb_build_array(q.id))
      order by random() limit 1;
  end if;
  if not found then raise exception 'No hay otra pregunta para cambiar'; end if;
  select jsonb_agg(case when elem = to_jsonb(p_question_id) then to_jsonb(v_new.id) else elem end)
    into v_ids from jsonb_array_elements(v_a.question_ids) as elem;
  delete from public.quiz_answers
    where attempt_id = p_attempt_id and question_id = p_question_id and tries = 0;
  update public.attempts set question_ids = v_ids, swaps_used = coalesce(swaps_used, 0) + 1
    where id = p_attempt_id returning * into v_a;
  return jsonb_build_object('question', public.lattquiz_question_json(v_new),
    'swaps_used', v_a.swaps_used,
    'swaps_left', greatest(coalesce(v_s.swaps, 3) - v_a.swaps_used, 0));
end $$;

-- Entrega de la prueba: el servidor califica lo que falte (p. ej. respuestas
-- guardadas sin conexión) y calcula aciertos, puntaje, temas y altitud.
-- El cliente no manda ningún puntaje.
create or replace function public.finish_exam_attempt(
  p_attempt_id uuid, p_answers jsonb default '[]'::jsonb,
  p_failures jsonb default '[]'::jsonb, p_status text default 'entregado',
  p_reason text default '') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_a public.attempts; v_item jsonb; v_qid uuid; v_total int;
  v_detail jsonb; v_topics jsonb; v_score numeric; v_max numeric;
  v_correct int; v_timeouts int; v_status text; v_review boolean;
begin
  select * into v_a from public.attempts where id = p_attempt_id for update;
  if not found or v_a.student_id <> v_p.id then raise exception 'Intento no encontrado'; end if;
  v_status := case when p_status = 'bloqueado' then 'bloqueado' else 'entregado' end;
  if v_a.status <> 'en_curso' then
    select count(*) into v_total from public.attempts where student_id = v_p.id;
    v_review := v_total >= 2;
    return jsonb_build_object('attempt_id', v_a.id, 'status', v_a.status,
      'score', v_a.score, 'max_score', v_a.max_score, 'pct', v_a.pct,
      'topics', coalesce(v_a.topics, '{}'::jsonb), 'altitude', coalesce(v_a.altitude, 0),
      'total_time_ms', coalesce(v_a.total_time_ms, 0), 'already_finished', true,
      'detail', case when v_review then coalesce(v_a.detail, '[]'::jsonb)
        else coalesce((select jsonb_agg(elem - 'correct') from jsonb_array_elements(coalesce(v_a.detail, '[]'::jsonb)) as elem), '[]'::jsonb) end);
  end if;
  for v_item in select * from jsonb_array_elements(coalesce(p_answers, '[]'::jsonb)) loop
    v_qid := (v_item ->> 'question_id')::uuid;
    if v_qid is not null and (v_a.question_ids @> jsonb_build_array(v_qid))
       and not exists (select 1 from public.quiz_answers
         where attempt_id = p_attempt_id and question_id = v_qid and tries >= 1) then
      perform public.grade_exam_answer(p_attempt_id, v_qid,
        v_item ->> 'answer', coalesce((v_item ->> 'timed_out')::boolean, false));
    end if;
  end loop;
  with qs as (
    select q, ord.n from jsonb_array_elements_text(v_a.question_ids) with ordinality as ord(id_text, n)
    join public.library_questions q on q.id = ord.id_text::uuid
  ), graded as (
    select qs.n, (qs.q).id as id, (qs.q).topic as topic, (qs.q).qtype as qtype,
      (qs.q).question as question, (qs.q).points as points, (qs.q).difficulty as difficulty,
      a.answer_text, coalesce(a.correct, false) as ok,
      coalesce(a.earned, 0) as earned, coalesce(a.timed_out, false) as timed_out,
      public.lattquiz_correct_text(qs.q) as correct_text
    from qs left join public.quiz_answers a
      on a.attempt_id = p_attempt_id and a.question_id = (qs.q).id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'n', n, 'id', id, 'topic', coalesce(topic, ''), 'type', qtype,
      'question', question, 'chosen', coalesce(answer_text, ''),
      'correct', correct_text, 'ok', ok, 'points', points, 'earned', earned,
      'difficulty', difficulty, 'timed_out', timed_out) order by n), '[]'::jsonb),
    coalesce(sum(earned), 0), coalesce(sum(points), 0),
    count(*) filter (where ok), count(*) filter (where timed_out)
  into v_detail, v_score, v_max, v_correct, v_timeouts from graded;
  select coalesce(jsonb_object_agg(topic, jsonb_build_object('ok', ok_n, 'total', total_n)), '{}'::jsonb)
    into v_topics from (
      select coalesce(elem ->> 'topic', '') as topic,
        count(*) filter (where (elem ->> 'ok')::boolean) as ok_n, count(*) as total_n
      from jsonb_array_elements(v_detail) as elem group by 1) t;
  update public.attempts set status = v_status, score = v_score, max_score = v_max,
      pct = case when v_max > 0 then round(v_score * 100.0 / v_max, 1) else 0 end,
      topics = v_topics, detail = v_detail,
      failures = coalesce(p_failures, '[]'::jsonb), timeouts = v_timeouts,
      reason = coalesce(p_reason, ''),
      altitude = case when mode = 'A_LA_CIMA' then v_score * 100 else 0 end,
      total_time_ms = greatest(0, (extract(epoch from (now() - started_at)) * 1000)::bigint),
      finished_at = now()
    where id = p_attempt_id returning * into v_a;
  select count(*) into v_total from public.attempts where student_id = v_p.id;
  v_review := v_total >= 2;
  return jsonb_build_object('attempt_id', v_a.id, 'status', v_a.status,
    'score', v_a.score, 'max_score', v_a.max_score, 'pct', v_a.pct,
    'topics', v_topics, 'altitude', coalesce(v_a.altitude, 0),
    'total_time_ms', coalesce(v_a.total_time_ms, 0),
    'correct_count', v_correct, 'timeouts', v_timeouts,
    'detail', case when v_review then v_detail
      else coalesce((select jsonb_agg(elem - 'correct') from jsonb_array_elements(v_detail) as elem), '[]'::jsonb) end);
end $$;

-- Intentos del alumno sin la respuesta correcta hasta agotar sus 2 intentos.
create or replace function public.student_attempts() returns jsonb
language plpgsql security definer set search_path = public stable as $$
declare v_p public.profiles := public.lattquiz_profile(); v_total int;
begin
  select count(*) into v_total from public.attempts where student_id = v_p.id;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', a.id, 'student_id', a.student_id, 'student_name', a.student_name,
      'group_name', a.group_name, 'attempt_no', a.attempt_no, 'status', a.status,
      'score', a.score, 'max_score', a.max_score, 'pct', a.pct,
      'topics', coalesce(a.topics, '{}'::jsonb), 'mode', a.mode,
      'altitude', coalesce(a.altitude, 0), 'total_time_ms', coalesce(a.total_time_ms, 0),
      'swaps_used', coalesce(a.swaps_used, 0), 'timeouts', coalesce(a.timeouts, 0),
      'failures', coalesce(a.failures, '[]'::jsonb), 'reason', coalesce(a.reason, ''),
      'started_at', a.started_at, 'finished_at', a.finished_at,
      'detail', case when v_total >= 2 then coalesce(a.detail, '[]'::jsonb)
        else coalesce((select jsonb_agg(elem - 'correct')
          from jsonb_array_elements(coalesce(a.detail, '[]'::jsonb)) as elem), '[]'::jsonb) end)
      order by a.started_at)
    from public.attempts a where a.student_id = v_p.id), '[]'::jsonb);
end $$;

-- Misiones (A la Cima, Red Estelar, diaria, exención): el servidor elige las
-- preguntas, califica cada respuesta y calcula el puntaje final.
create or replace function public.start_quiz_mission(p_mode text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_s public.exam_settings; v_bank uuid := public.lattquiz_active_bank_id();
  v_run uuid; v_questions jsonb; v_ids jsonb; v_nodes jsonb := null;
  v_daily public.daily_missions; v_count int; v_legend text := '';
begin
  if p_mode not in ('A_LA_CIMA', 'MAPA_TEMATICO', 'DIARIA', 'EXENCION') then
    raise exception 'Modo no válido';
  end if;
  select * into v_s from public.exam_settings where id = 1;
  perform pg_advisory_xact_lock(hashtext('lattquiz-mission-' || v_p.id::text || '-' || p_mode));
  if v_bank is null then raise exception 'El banco madre aún no está activado'; end if;
  if p_mode = 'DIARIA' then
    if not coalesce(v_s.daily_enabled, true) then raise exception 'La misión diaria está desactivada'; end if;
    select * into v_daily from public.daily_missions
      where student_id = v_p.id and mission_date = current_date for update;
    if found and v_daily.answered then
      return jsonb_build_object('already', true, 'correct', v_daily.correct,
        'wildcard_granted', coalesce(v_daily.wildcard_granted, ''));
    end if;
    if found and v_daily.run_id is not null then
      select r.question_ids into v_ids from public.quiz_runs r where r.id = v_daily.run_id;
      select jsonb_agg(public.lattquiz_question_json(q)) into v_questions
        from public.library_questions q where q.id = v_daily.question_id;
      return jsonb_build_object('run_id', v_daily.run_id, 'mode', p_mode,
        'questions', coalesce(v_questions, '[]'::jsonb));
    end if;
  end if;
  if p_mode = 'EXENCION' then
    if not public.lattquiz_is_exempt(v_p.id, v_p.matricula) then
      raise exception 'No tienes exención activa';
    end if;
    select coalesce(nullif(trim(e.message), ''), coalesce(v_s.exemption_message, ''))
      into v_legend from public.exemptions e where e.active
      and (e.student_id = v_p.id
        or (trim(coalesce(e.matricula, '')) <> ''
          and lower(trim(e.matricula)) = lower(trim(coalesce(v_p.matricula, '')))))
      order by e.created_at desc limit 1;
  end if;
  if p_mode = 'MAPA_TEMATICO' then
    with topics as (
      select topic, count(*) as n from public.library_questions
      where bank_id = v_bank and coalesce(trim(topic), '') <> ''
      group by topic order by n desc, topic limit 6
    ), picked as (
      select q.id, q.topic, row_number() over (partition by q.topic order by random()) as rn
      from public.library_questions q join topics t on t.topic = q.topic
      where q.bank_id = v_bank
    ), chosen as (
      select * from picked where rn <= greatest(coalesce(v_s.mapa_per_node, 3), 1)
    )
    select jsonb_agg(public.lattquiz_question_json(q) order by c.topic, c.rn),
           jsonb_agg(q.id order by c.topic, c.rn),
           (select jsonb_agg(jsonb_build_object('id', t.topic, 'label', t.topic,
              'topic', t.topic,
              'deps', case when t.prev is null then '[]'::jsonb
                else jsonb_build_array(t.prev) end) order by t.topic)
            from (select topic, lag(topic) over (order by topic) as prev from topics) t)
      into v_questions, v_ids, v_nodes
      from chosen c join public.library_questions q on q.id = c.id;
  elsif p_mode = 'DIARIA' then
    select jsonb_agg(public.lattquiz_question_json(q)), jsonb_agg(q.id)
      into v_questions, v_ids from (
        select * from public.library_questions where bank_id = v_bank
        order by md5(v_p.id::text || current_date::text || id::text) limit 1) q;
  else
    v_count := case when p_mode = 'A_LA_CIMA'
      then greatest(coalesce(v_s.cima_questions, 15), 1) else 1 end;
    with picked as (
      select q.id, row_number() over (partition by coalesce(q.topic, '') order by random()) as rn
      from public.library_questions q where q.bank_id = v_bank
    ), chosen as (select id, random() as ord from picked order by rn asc, random() limit v_count)
    select jsonb_agg(public.lattquiz_question_json(q) order by c.ord),
           jsonb_agg(q.id order by c.ord)
      into v_questions, v_ids
      from chosen c join public.library_questions q on q.id = c.id;
  end if;
  if v_ids is null or jsonb_array_length(v_ids) = 0 then
    raise exception 'El banco activo no tiene preguntas';
  end if;
  insert into public.quiz_runs (student_id, student_name, group_name, mode, status,
      bank_id, question_ids, detail)
    values (v_p.id, v_p.full_name, v_p.group_name, p_mode, 'en_curso', v_bank, v_ids,
      jsonb_build_object('nodes', coalesce(v_nodes, '[]'::jsonb), 'legend', v_legend))
    returning id into v_run;
  if p_mode = 'DIARIA' then
    insert into public.daily_missions (student_id, mission_date, question_id, run_id)
      values (v_p.id, current_date, (v_ids ->> 0)::uuid, v_run)
      on conflict (student_id, mission_date) do update
        set question_id = excluded.question_id, run_id = excluded.run_id
        where not public.daily_missions.answered;
  end if;
  return jsonb_build_object('run_id', v_run, 'mode', p_mode, 'bank_id', v_bank,
    'questions', coalesce(v_questions, '[]'::jsonb),
    'nodes', coalesce(v_nodes, '[]'::jsonb), 'legend', v_legend);
end $$;

create or replace function public.grade_mission_answer(
  p_run_id uuid, p_question_id uuid, p_answer text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_r public.quiz_runs; v_q public.library_questions; v_ok boolean;
begin
  select * into v_r from public.quiz_runs where id = p_run_id for update;
  if not found or v_r.student_id <> v_p.id then raise exception 'Misión no encontrada'; end if;
  if v_r.status <> 'en_curso' then raise exception 'Esta misión ya terminó'; end if;
  if not (v_r.question_ids @> jsonb_build_array(p_question_id)) then
    raise exception 'Esa pregunta no es de tu misión';
  end if;
  select * into v_q from public.library_questions where id = p_question_id;
  if not found then raise exception 'Pregunta no encontrada'; end if;
  if exists (select 1 from public.quiz_answers
      where run_id = p_run_id and question_id = p_question_id and tries >= 1) then
    raise exception 'Esa pregunta ya quedó respondida';
  end if;
  v_ok := public.lattquiz_is_correct(v_q, p_answer);
  insert into public.quiz_answers (run_id, question_id, answer_text, correct,
      earned, points, tries, answered_at)
    values (p_run_id, p_question_id, p_answer, v_ok,
      case when v_ok then v_q.points else 0 end, v_q.points, 1, now())
    on conflict (run_id, question_id) where run_id is not null do update
      set answer_text = excluded.answer_text, correct = excluded.correct,
          earned = excluded.earned, points = excluded.points, tries = 1,
          answered_at = now();
  return jsonb_build_object('graded', true, 'correct', v_ok,
    'earned', case when v_ok then v_q.points else 0 end, 'points', v_q.points,
    'feedback', coalesce(v_q.feedback, ''),
    'correct_text', case when v_ok then null else public.lattquiz_correct_text(v_q) end);
end $$;

create or replace function public.finish_quiz_mission(
  p_run_id uuid, p_answers jsonb default '[]'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_p public.profiles := public.lattquiz_profile();
  v_r public.quiz_runs; v_item jsonb; v_qid uuid;
  v_score numeric; v_max numeric; v_correct int; v_total int;
  v_grant text := ''; v_daily_ok boolean; v_kinds text[] := array['fifty', 'freeze', 'second'];
begin
  select * into v_r from public.quiz_runs where id = p_run_id for update;
  if not found or v_r.student_id <> v_p.id then raise exception 'Misión no encontrada'; end if;
  if v_r.status <> 'en_curso' then
    return jsonb_build_object('run_id', v_r.id, 'mode', v_r.mode, 'status', v_r.status,
      'score', v_r.score, 'max_score', v_r.max_score, 'pct', v_r.pct,
      'altitude', coalesce(v_r.altitude, 0),
      'total_time_ms', coalesce(v_r.total_time_ms, 0), 'already_finished', true,
      'legend', coalesce(v_r.detail ->> 'legend', ''));
  end if;
  for v_item in select * from jsonb_array_elements(coalesce(p_answers, '[]'::jsonb)) loop
    v_qid := (v_item ->> 'question_id')::uuid;
    if v_qid is not null and (v_r.question_ids @> jsonb_build_array(v_qid))
       and not exists (select 1 from public.quiz_answers
         where run_id = p_run_id and question_id = v_qid and tries >= 1) then
      perform public.grade_mission_answer(p_run_id, v_qid, v_item ->> 'answer');
    end if;
  end loop;
  select coalesce(sum(coalesce(a.earned, 0)), 0), coalesce(sum(q.points), 0),
      count(*) filter (where coalesce(a.correct, false)), count(*)
    into v_score, v_max, v_correct, v_total
    from jsonb_array_elements_text(v_r.question_ids) as ord(id_text)
    join public.library_questions q on q.id = ord.id_text::uuid
    left join public.quiz_answers a on a.run_id = p_run_id and a.question_id = q.id;
  update public.quiz_runs set status = 'entregado', score = v_score, max_score = v_max,
      pct = case when v_max > 0 then round(v_score * 100.0 / v_max, 1) else 0 end,
      altitude = case when mode = 'A_LA_CIMA' then v_score * 100 else 0 end,
      total_time_ms = greatest(0, (extract(epoch from (now() - created_at)) * 1000)::bigint),
      finished_at = now(),
      detail = coalesce(detail, '{}'::jsonb) || jsonb_build_object(
        'correct', v_correct, 'total', v_total)
    where id = p_run_id returning * into v_r;
  if v_r.mode = 'DIARIA' then
    select coalesce(a.correct, false) into v_daily_ok
      from public.quiz_answers a where a.run_id = p_run_id limit 1;
    update public.daily_missions set answered = true,
        correct = coalesce(v_daily_ok, false)
      where student_id = v_p.id and mission_date = current_date and not answered;
    if found and coalesce(v_daily_ok, false) then
      v_grant := v_kinds[1 + floor(random() * 3)::int];
      insert into public.student_wildcards (student_id, fifty, freeze_time, second_chance)
        values (v_p.id, case when v_grant = 'fifty' then 1 else 0 end,
          case when v_grant = 'freeze' then 1 else 0 end,
          case when v_grant = 'second' then 1 else 0 end)
        on conflict (student_id) do update set
          fifty = public.student_wildcards.fifty + excluded.fifty,
          freeze_time = public.student_wildcards.freeze_time + excluded.freeze_time,
          second_chance = public.student_wildcards.second_chance + excluded.second_chance,
          updated_at = now();
      update public.daily_missions set wildcard_granted = v_grant
        where student_id = v_p.id and mission_date = current_date;
    end if;
  end if;
  return jsonb_build_object('run_id', v_r.id, 'mode', v_r.mode, 'status', v_r.status,
    'score', v_r.score, 'max_score', v_r.max_score, 'pct', v_r.pct,
    'altitude', coalesce(v_r.altitude, 0),
    'total_time_ms', coalesce(v_r.total_time_ms, 0),
    'correct_count', v_correct, 'total', v_total,
    'wildcard_granted', v_grant,
    'legend', coalesce(v_r.detail ->> 'legend', ''));
end $$;

-- Las funciones viejas confiaban en el puntaje del navegador: quedan cerradas.
create or replace function public.record_quiz_run(
  p_mode text, p_score numeric, p_max numeric, p_altitude numeric,
  p_total_time_ms bigint, p_detail jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: el puntaje ahora lo calcula el servidor'; end $$;
create or replace function public.complete_daily_mission(
  p_date date, p_ref text, p_correct boolean) returns text
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: la misión diaria ahora la califica el servidor'; end $$;
create or replace function public.consume_wildcards(
  p_fifty int, p_freeze_time int, p_second int) returns void
language plpgsql security definer set search_path = public as $$
begin raise exception 'Actualiza la página: los comodines ahora los cuenta el servidor'; end $$;

revoke execute on function public.lattquiz_norm(text),
  public.lattquiz_correct_text(public.library_questions),
  public.lattquiz_is_correct(public.library_questions, text),
  public.lattquiz_question_json(public.library_questions),
  public.lattquiz_active_bank_id(), public.lattquiz_profile(),
  public.lattquiz_is_exempt(uuid, text) from public, anon, authenticated;
grant execute on function public.student_bank_summary(), public.student_library_questions(),
  public.start_exam_attempt(), public.grade_exam_answer(uuid, uuid, text, boolean),
  public.use_exam_wildcard(uuid, text, uuid), public.swap_exam_question(uuid, uuid),
  public.finish_exam_attempt(uuid, jsonb, jsonb, text, text), public.student_attempts(),
  public.start_quiz_mission(text), public.grade_mission_answer(uuid, uuid, text),
  public.finish_quiz_mission(uuid, jsonb),
  public.record_quiz_run(text, numeric, numeric, numeric, bigint, jsonb),
  public.complete_daily_mission(date, text, boolean),
  public.consume_wildcards(int, int, int) to authenticated;

-- LattQuiz · Semilla del banco madre (132 del parcial + 100 aritmética + 100 álgebra)
-- Idempotente: si un reactivo ya existe (misma clave) no se duplica ni se pisa tu edición.
-- OJO: no traduzcas la página de Supabase; pega el SQL en inglés tal cual.
-- Este archivo NO se sube a Vercel: solo se corre una vez en Supabase → SQL Editor.
insert into public.library_banks (name, subject, slug) select 'Banco madre · Parcial LattQuiz (132)', 'Matemáticas', 'banco-madre-parcial' where not exists (select 1 from public.library_banks where slug = 'banco-madre-parcial');
insert into public.library_banks (name, subject, slug) select 'Aritmética básica (100)', 'Aritmética', 'aritmetica-basica' where not exists (select 1 from public.library_banks where slug = 'aritmetica-basica');
insert into public.library_banks (name, subject, slug) select 'Álgebra básica (100)', 'Álgebra', 'algebra-basica' where not exists (select 1 from public.library_banks where slug = 'algebra-basica');
-- Banco madre · Parcial LattQuiz (132): 132 reactivos
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3} y B = {3, 4, 5}, ¿cuánto es A ∪ B?', '["{1, 2, 3, 4, 5}", "{3}", "{1, 2}", "{1, 2, 3, 3, 4, 5}"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {1, 2, 3, 4, 5}.', '', 'h8d4c3926', 'integrado-000'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3} y B = {3, 4, 5}, ¿cuánto es A ∩ B?', '["{1, 2}", "{3}", "{4, 5}", "∅"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {3}.', '', 'h8d4bacc5', 'integrado-001'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3} y B = {3, 4, 5}, ¿cuánto es A − B?', '["{3}", "{4, 5}", "{1, 2}", "{1, 2, 3}"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {1, 2}.', '', 'h8d3f100e', 'integrado-002'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3} y B = {3, 4, 5}, ¿cuánto es B − A?', '["{1, 2}", "{3, 4, 5}", "{3}", "{4, 5}"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {4, 5}.', '', 'h8f94388e', 'integrado-003'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'El universo es U = {1, 2, 3, 4, 5, 6} y A = {2, 4, 6}. ¿Cuál es el complemento de A?', '["{1, 3, 5}", "{2, 4, 6}", "{1, 2, 3}", "∅"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {1, 3, 5}.', '', 'h94d87ffa', 'integrado-004'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Cuál es la cardinalidad de {a, b, c, d}?', '["3", "4", "5", "2"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 4.', '', 'h86ffba8', 'integrado-005'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Qué símbolo representa al conjunto vacío?', '["∪", "∩", "∅", "∈"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es ∅.', '', 'hf624f28b', 'integrado-006'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Cuál de estos es subconjunto de {1, 2, 3, 4}?', '["{2, 5}", "{0, 1}", "{4, 6}", "{2, 4}"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {2, 4}.', '', 'hd105f9bc', 'integrado-007'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {5, 10, 15}, ¿qué elemento pertenece a A (∈ A)?', '["10", "7", "20", "0"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 10.', '', 'ha975e1ac', 'integrado-008'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {5, 10, 15}, ¿qué elemento NO pertenece a A?', '["5", "12", "15", "10"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 12.', '', 'h866e4f6f', 'integrado-009'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'La unión A ∪ B contiene…', '["solo los elementos comunes", "solo los de A", "los elementos de A y de B, sin repetir", "ningún elemento"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es los elementos de A y de B, sin repetir.', '', 'h3f70fa03', 'integrado-010'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'La intersección A ∩ B contiene…', '["todos los elementos de ambos", "solo los de B", "los que están en A pero no en B", "solo los elementos que están en ambos"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es solo los elementos que están en ambos.', '', 'h3e14827f', 'integrado-011'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Dos conjuntos son disjuntos cuando…', '["no tienen elementos en común", "son iguales", "uno contiene al otro", "tienen los mismos elementos"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es no tienen elementos en común.', '', 'h68e77a1', 'integrado-012'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'El conjunto {x | x es par positivo menor que 10} es…', '["{0, 2, 4, 6, 8}", "{2, 4, 6, 8}", "{1, 3, 5, 7, 9}", "{2, 4, 6, 8, 10}"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {2, 4, 6, 8}.', '', 'hc2afb92d', 'integrado-013'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Cuántos subconjuntos tiene un conjunto de 3 elementos?', '["6", "9", "8", "3"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 8.', '', 'h714c99bd', 'integrado-014'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Cuántos subconjuntos tiene un conjunto de 4 elementos?', '["8", "12", "20", "16"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 16.', '', 'ha23ff71e', 'integrado-015'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3, 4} y B = {2, 4, 6}, ¿cuánto es A ∩ B?', '["{2, 4}", "{1, 3}", "{6}", "{1, 2, 3, 4, 6}"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {2, 4}.', '', 'h16a16719', 'integrado-016'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'Si A = {1, 2, 3, 4} y B = {2, 4, 6}, ¿cuánto es A ∪ B?', '["{2, 4}", "{1, 2, 3, 4, 6}", "{1, 3, 6}", "{1, 2, 3, 4}"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es {1, 2, 3, 4, 6}.', '', 'h16a1f37a', 'integrado-017'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'En un diagrama de Venn, la región que se traslapa entre dos círculos representa…', '["la unión", "la diferencia", "la intersección", "el complemento"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es la intersección.', '', 'h6368ef84', 'integrado-018'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'El conjunto de letras distintas de la palabra «casa» es {c, a, s}. Su cardinalidad es…', '["4", "2", "5", "3"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Teoría de Conjuntos: la respuesta correcta es 3.', '', 'h7f79417f', 'integrado-019'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'En un grafo, los puntos se llaman… y las líneas que los unen…', '["vértices y aristas", "aristas y vértices", "nodos y círculos", "lados y ángulos"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es vértices y aristas.', '', 'h4a785d9e', 'integrado-020'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un triángulo visto como grafo tiene…', '["3 vértices y 2 aristas", "3 vértices y 3 aristas", "2 vértices y 3 aristas", "4 vértices y 3 aristas"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 3 vértices y 3 aristas.', '', 'h1c24246a', 'integrado-021'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'En un triángulo, el grado de cada vértice es…', '["1", "3", "2", "0"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 2.', '', 'h3df10f30', 'integrado-022'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un cuadrado con una diagonal tiene cuántas aristas?', '["4", "6", "3", "5"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 5.', '', 'h219c8688', 'integrado-023'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'El camino A–B–C–D tiene una longitud de…', '["3 aristas", "4 aristas", "2 aristas", "5 aristas"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 3 aristas.', '', 'hb5cc15de', 'integrado-024')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'En una estrella, un vértice central se une con 4 hojas. El grado del centro es…', '["1", "4", "5", "2"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 4.', '', 'hff3221c9', 'integrado-025'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'En el grafo completo K₄ (cada vértice unido con todos los demás) hay…', '["4 aristas", "8 aristas", "6 aristas", "12 aristas"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Teoría de Grafos: la respuesta correcta es 6 aristas.', '', 'ha8a2b1fe', 'integrado-026'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Usando n(n−1)/2, el grafo completo K₅ tiene…', '["15 aristas", "5 aristas", "20 aristas", "10 aristas"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es 10 aristas.', '', 'h7b6bc0ae', 'integrado-027'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un árbol con 6 vértices tiene cuántas aristas?', '["5", "6", "7", "4"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es 5.', '', 'h6647912d', 'integrado-028'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Si un grafo tiene 7 aristas, la suma de los grados de todos sus vértices es…', '["7", "14", "21", "49"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es 14.', '', 'h908dcb60', 'integrado-029'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un grafo dirigido se distingue porque sus aristas…', '["tienen pesos", "son curvas", "tienen dirección (flechas)", "no existen"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es tienen dirección (flechas).', '', 'hb84a2b9a', 'integrado-030'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un grafo ponderado es útil para representar…', '["colores", "distancias o costos entre lugares", "solo círculos", "conjuntos vacíos"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es distancias o costos entre lugares.', '', 'ha7a5b91e', 'integrado-031'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un grafo es conexo cuando…', '["tiene un ciclo", "todos sus vértices tienen grado par", "desde cualquier vértice puedes llegar a cualquier otro", "tiene un vértice aislado"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es desde cualquier vértice puedes llegar a cualquier otro.', '', 'h62f15fdb', 'integrado-032'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un ciclo es un camino que…', '["nunca repite aristas y termina donde empezó", "no tiene vértices", "va en línea recta", "tiene grado cero"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Teoría de Grafos: la respuesta correcta es nunca repite aristas y termina donde empezó.', '', 'he05b9a55', 'integrado-033'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un lazo (loop) en un grafo es una arista que…', '["une dos vértices distintos", "sale y regresa al mismo vértice", "no toca ningún vértice", "une tres vértices"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es sale y regresa al mismo vértice.', '', 'ha56d539f', 'integrado-034'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Dos vértices son adyacentes cuando…', '["están lejos", "tienen el mismo grado", "están unidos directamente por una arista", "están aislados"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es están unidos directamente por una arista.', '', 'h32251f01', 'integrado-035'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un vértice aislado tiene grado…', '["1", "2", "infinito", "0"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es 0.', '', 'hc59b3aff', 'integrado-036'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Para recorrer todas las aristas sin levantar el lápiz y volver al inicio (circuito de Euler), todos los vértices deben tener grado…', '["par", "impar", "cero", "mayor que 3"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es par.', '', 'h14133eda', 'integrado-037'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Rutas: A–B cuesta 2, B–C cuesta 3 y A–C directo cuesta 7. El camino más corto de A a C cuesta…', '["7", "5, pasando por B", "2", "9"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es 5, pasando por B.', '', 'hbeb54c98', 'integrado-038'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un vértice al que llegan 3 aristas tiene grado…', '["1", "2", "3", "6"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Teoría de Grafos: la respuesta correcta es 3.', '', 'h89b8ef77', 'integrado-039'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'La forma general de una ecuación cuadrática es…', '["ax + b = 0", "ax² + bx + c = 0, con a ≠ 0", "ax³ + bx = 0", "a/x + b = 0"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es ax² + bx + c = 0, con a ≠ 0.', '', 'h2a487d28', 'integrado-040'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'En 2x² − 5x + 3 = 0, los coeficientes son…', '["a = 2, b = 5, c = 3", "a = −5, b = 2, c = 3", "a = 2, b = −5, c = 3", "a = 3, b = −5, c = 2"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es a = 2, b = −5, c = 3.', '', 'haac044b3', 'integrado-041'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Las soluciones de x² − 5x + 6 = 0 son…', '["x = 1 y x = 6", "x = −2 y x = −3", "x = 5 y x = 6", "x = 2 y x = 3"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x = 2 y x = 3.', '', 'h82d5059f', 'integrado-042'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Las soluciones de x² − 9 = 0 son…', '["x = 3 y x = −3", "x = 9 y x = −9", "x = 3 solamente", "no tiene solución"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x = 3 y x = −3.', '', 'h29df384a', 'integrado-043'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Las soluciones de x² + 7x + 12 = 0 son…', '["x = 3 y x = 4", "x = −3 y x = −4", "x = 7 y x = 12", "x = −7 y x = −12"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x = −3 y x = −4.', '', 'hd49afe47', 'integrado-044'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Las soluciones de x² − 4x = 0 son…', '["x = 4 solamente", "x = −4 y x = 0", "x = 0 y x = 4", "x = 2 y x = −2"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x = 0 y x = 4.', '', 'hfc3f65d', 'integrado-045'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Si 2x² = 18, entonces x vale…', '["9", "±9", "±6", "±3"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es ±3.', '', 'hff0374e8', 'integrado-046'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Si (x − 2)(x + 5) = 0, las soluciones son…', '["x = 2 y x = −5", "x = −2 y x = 5", "x = 2 y x = 5", "x = −2 y x = −5"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x = 2 y x = −5.', '', 'h46fa771e', 'integrado-047'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Una ecuación cuadrática puede tener como máximo…', '["1 solución", "2 soluciones", "3 soluciones", "infinitas soluciones"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 2 soluciones.', '', 'ha6b28991', 'integrado-048'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'En x² − 7x + 10 = 0, la suma de las raíces es…', '["−7", "10", "7", "−10"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 7.', '', 'h97f2b17d', 'integrado-049')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'En x² − 7x + 10 = 0, el producto de las raíces es…', '["7", "−7", "−10", "10"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 10.', '', 'ha77cdedb', 'integrado-050'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', '¿Cuál de estas ecuaciones es cuadrática?', '["3x² − 2x + 1 = 0", "5x − 10 = 0", "x³ − 8 = 0", "2x + 3y = 7"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 3x² − 2x + 1 = 0.', '', 'hdc08bad9', 'integrado-051'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'La gráfica de y = ax² + bx + c es una parábola que abre hacia arriba cuando…', '["a < 0", "a > 0", "b > 0", "c > 0"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es a > 0.', '', 'h3f8b5826', 'integrado-052'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'La ecuación x² − 6x + 9 = 0 tiene…', '["dos soluciones distintas", "ninguna solución real", "una solución repetida: x = 3", "solución x = −3"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es una solución repetida: x = 3.', '', 'ha1e2fcef', 'integrado-053'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'La factorización de x² + 5x + 6 es…', '["(x + 1)(x + 6)", "(x − 2)(x − 3)", "(x + 5)(x + 1)", "(x + 2)(x + 3)"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es (x + 2)(x + 3).', '', 'h9b449568', 'integrado-054'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Si x² = 25, x puede valer…', '["5 y −5", "solo 5", "25 y −25", "12.5"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 5 y −5.', '', 'h35f15bda', 'integrado-055'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', '¿Cuál valor sí satisface x² − 3x + 2 = 0?', '["3", "1", "−1", "0"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 1.', '', 'h1f9eef4c', 'integrado-056'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Para completar el cuadrado en x² + 6x + ___, el número que falta es…', '["6", "3", "9", "36"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es 9.', '', 'hbaf1e7da', 'integrado-057'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'La ecuación con raíces x = 1 y x = 4 es…', '["x² + 5x + 4 = 0", "x² − 4x + 1 = 0", "x² − 5x − 4 = 0", "x² − 5x + 4 = 0"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es x² − 5x + 4 = 0.', '', 'hd6922e56', 'integrado-058'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'Si a = 0 en ax² + bx + c = 0, la ecuación deja de ser cuadrática porque se vuelve…', '["lineal", "cúbica", "exponencial", "una fracción"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Ecuaciones Cuadráticas: la respuesta correcta es lineal.', '', 'h5bd4fc4a', 'integrado-059'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'La fórmula general para ax² + bx + c = 0 es…', '["x = (−b ± √(b² − 4ac)) / (2a)", "x = (b ± √(b² − 4ac)) / (2a)", "x = (−b ± √(b² + 4ac)) / a", "x = (−b ± √(4ac − b²)) / (2a)"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es x = (−b ± √(b² − 4ac)) / (2a).', '', 'ha01aab73', 'integrado-060'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'El discriminante D se calcula como…', '["D = b² + 4ac", "D = b² − 4ac", "D = 4ac − b", "D = −b / (2a)"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es D = b² − 4ac.', '', 'hf587e7e5', 'integrado-061'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para x² − 5x + 6 = 0, el discriminante vale…', '["25", "−1", "1", "49"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es 1.', '', 'h29a7e189', 'integrado-062'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para 2x² + 3x − 2 = 0, el discriminante vale…', '["9", "−7", "7", "25"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es 25.', '', 'h1e081275', 'integrado-063'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para x² + 2x + 5 = 0, el discriminante vale…', '["−16", "24", "16", "−24"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es −16.', '', 'hfc57827e', 'integrado-064'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para x² − 6x + 9 = 0, el discriminante vale…', '["36", "0", "−36", "12"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es 0.', '', 'hc2b3a3ad', 'integrado-065'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'En 3x² − 4x − 7 = 0, los valores de a, b y c son…', '["a = 3, b = 4, c = 7", "a = −4, b = 3, c = −7", "a = 3, b = −4, c = −7", "a = 3, b = −4, c = 7"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Fórmula General: la respuesta correcta es a = 3, b = −4, c = −7.', '', 'hbbcbe951', 'integrado-066'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si b = −5, entonces −b en la fórmula vale…', '["−5", "0", "25", "5"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es 5.', '', 'h801abb1e', 'integrado-067'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si a = 2, el denominador 2a de la fórmula vale…', '["4", "2", "1", "8"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es 4.', '', 'h6260011f', 'integrado-068'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si D > 0, la ecuación tiene…', '["ninguna solución real", "dos soluciones reales distintas", "una solución repetida", "tres soluciones"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es dos soluciones reales distintas.', '', 'hcfb4fee2', 'integrado-069'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si D < 0, la ecuación tiene…', '["dos soluciones reales", "una solución repetida", "ninguna solución real", "solución cero"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es ninguna solución real.', '', 'hea5c69a0', 'integrado-070'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si D = 0, la única solución se calcula como…', '["x = b / (2a)", "x = −b / a", "x = c / (2a)", "x = −b / (2a)"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es x = −b / (2a).', '', 'h8748f99c', 'integrado-071'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si D = 25, entonces √D vale…', '["5", "25", "12.5", "±25"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es 5.', '', 'h83a010d4', 'integrado-072'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para x² − 4x + 4 = 0, usando x = −b/(2a), la solución es…', '["−2", "2", "4", "0"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Fórmula General: la respuesta correcta es 2.', '', 'h33bac33a', 'integrado-073'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Con a = 1, b = −5, c = 6, la fórmula da x = (5 ± 1)/2, así que las raíces son…', '["5 y 1", "6 y 0", "3 y 2", "−3 y −2"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es 3 y 2.', '', 'h8045256b', 'integrado-074')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Con a = 2, b = −8, c = 6: D = 64 − 48 = 16 y x = (8 ± 4)/4. Las raíces son…', '["8 y 4", "2 y −2", "4 y 0", "3 y 1"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es 3 y 1.', '', 'h85f43cf5', 'integrado-075'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Un error muy común al usar la fórmula general es…', '["olvidar el signo de b", "usar calculadora", "escribir la ecuación en forma estándar", "identificar a, b y c"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es olvidar el signo de b.', '', 'hc03f8a16', 'integrado-076'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'La fórmula general solo se puede aplicar si…', '["c = 0", "a ≠ 0", "b = 0", "D es positivo"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es a ≠ 0.', '', 'he0d5c18c', 'integrado-077'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Para resolver x² = 5x − 6 con la fórmula, primero se reescribe como…', '["x² + 5x − 6 = 0", "x² − 5x − 6 = 0", "x² − 5x + 6 = 0", "5x − 6 = 0"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es x² − 5x + 6 = 0.', '', 'h6598c318', 'integrado-078'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'El primer paso para usar la fórmula general es…', '["sacar la raíz cuadrada", "dividir entre 2a", "sustituir valores al azar", "poner la ecuación en la forma ax² + bx + c = 0 e identificar a, b y c"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Fórmula General: la respuesta correcta es poner la ecuación en la forma ax² + bx + c = 0 e identificar a, b y c.', '', 'h7ff93716', 'integrado-079'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'La fórmula del interés simple es…', '["I = P · r · t", "I = P(1 + r)ⁿ", "I = P + r + t", "I = P / (r · t)"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es I = P · r · t.', '', 'h54c05a7f', 'integrado-080'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'El monto con interés compuesto se calcula con…', '["M = P(1 + rt)", "M = P(1 + r)ⁿ", "M = P + rⁿ", "M = P · r · n"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es M = P(1 + r)ⁿ.', '', 'h1466e3cf', 'integrado-081'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$1,000 al 10% simple por 2 años genera un interés de…', '["$100", "$120", "$200", "$1,200"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $200.', '', 'h95eccbb5', 'integrado-082'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$1,000 al 10% simple por 2 años se convierte en un monto de…', '["$1,100", "$1,210", "$200", "$1,200"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $1,200.', '', 'h6ed176f0', 'integrado-083'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$5,000 al 5% simple por 3 años genera un interés de…', '["$750", "$250", "$5,750", "$150"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $750.', '', 'haae2116e', 'integrado-084'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$2,000 al 8% simple por 1 año genera un interés de…', '["$80", "$160", "$2,160", "$16"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $160.', '', 'h89e40799', 'integrado-085'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$10,000 al 12% anual simple por 6 meses (t = 0.5) genera…', '["$1,200", "$120", "$600", "$10,600"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $600.', '', 'h450c3af7', 'integrado-086'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$1,000 al 10% compuesto anual por 2 años se convierte en…', '["$1,200", "$1,100", "$210", "$1,210"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $1,210.', '', 'h3e8e185d', 'integrado-087'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$1,000 al 20% compuesto anual por 2 años se convierte en…', '["$1,440", "$1,400", "$1,200", "$440"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $1,440.', '', 'hf7544a1e', 'integrado-088'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'La diferencia clave del interés compuesto es que…', '["nunca crece", "genera interés también sobre los intereses ya ganados", "solo se calcula una vez", "no usa tasa"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es genera interés también sobre los intereses ya ganados.', '', 'h7a2b257e', 'integrado-089'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'A largo plazo, con la misma tasa, crece más rápido el interés…', '["simple", "ninguno, crecen igual", "compuesto", "el de menor plazo"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es compuesto.', '', 'h26ce1b41', 'integrado-090'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'Una tasa del 5% se escribe en decimal como…', '["5", "0.5", "50", "0.05"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es 0.05.', '', 'hd07d50cc', 'integrado-091'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'Si I = $300, P = $1,000 y r = 10% simple, el tiempo t es…', '["3 años", "0.3 años", "30 años", "1 año"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es 3 años.', '', 'h5c14a991', 'integrado-092'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'Si I = $200, P = $1,000 y t = 2 años en interés simple, la tasa r es…', '["20%", "10%", "2%", "5%"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es 10%.', '', 'hf633eb11', 'integrado-093'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$1,000 al 10% compuesto anual por 3 años se convierte en…', '["$1,300", "$1,210", "$1,331", "$331"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $1,331.', '', 'h6c3b71e', 'integrado-094'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$3,000 al 4% simple por 5 años se convierte en un monto de…', '["$3,600", "$600", "$3,120", "$3,040"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $3,600.', '', 'h4db9af08', 'integrado-095'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'En I = P · r · t, la P representa…', '["el porcentaje", "el plazo", "el capital inicial", "el monto final"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es el capital inicial.', '', 'hbd61e29e', 'integrado-096'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'Para que la fórmula funcione, la tasa y el tiempo deben estar…', '["en unidades distintas", "en la misma unidad de tiempo (ej. tasa anual con tiempo en años)", "siempre en meses", "sin unidades"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es en la misma unidad de tiempo (ej. tasa anual con tiempo en años).', '', 'h70f0eddf', 'integrado-097'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '$800 al 25% simple por 2 años se convierte en…', '["$1,000", "$400", "$1,250", "$1,200"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es $1,200.', '', 'h3d098754', 'integrado-098'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'Si el interés se capitaliza cada mes, eso significa que los intereses se suman al capital…', '["una vez al año", "cada mes y empiezan a generar más interés", "nunca", "solo al final"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Interés Simple y Compuesto: la respuesta correcta es cada mes y empiezan a generar más interés.', '', 'h2119d0c0', 'integrado-099')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Una bacteria se duplica cada hora. Si empiezas con 100, en 3 horas tendrás…', '["300", "600", "800", "400"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 800.', '', 'h5b0927e4', 'integrado-100'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Empiezas con 50 y la cantidad se duplica 4 veces seguidas. Terminas con…', '["200", "400", "100", "800"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 800.', '', 'h1b0fd1d6', 'integrado-101'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Cada enfermo contagia a 2 personas nuevas. Si empieza 1 enfermo, los casos nuevos de la tercera ronda son…', '["8", "6", "3", "4"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 8.', '', 'h9265bc6f', 'integrado-102'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Tres personas cuentan un rumor y cada una se lo cuenta a 3 personas nuevas. ¿Cuántas personas nuevas lo saben en esa ronda?', '["6", "9", "3", "12"]'::jsonb, 1, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 9.', '', 'h2e7b2cda', 'integrado-103'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Un crecimiento es exponencial cuando la cantidad…', '["suma lo mismo cada periodo", "se queda igual", "se multiplica por el mismo factor cada periodo", "disminuye siempre"]'::jsonb, 2, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es se multiplica por el mismo factor cada periodo.', '', 'h9f86084d', 'integrado-104'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Una población que crece 10% cada año sigue un modelo…', '["lineal", "constante", "decreciente", "exponencial"]'::jsonb, 3, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es exponencial.', '', 'h9ceb4c0', 'integrado-105'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'La propagación de un virus es más rápida cuando…', '["hay más contactos entre personas", "las personas se aíslan", "hay menos población", "nadie sale de casa"]'::jsonb, 0, '', 1, 'EASY', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es hay más contactos entre personas.', '', 'h76c8d4b4', 'integrado-106'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'La propagación se frena (curva en forma de S) cuando…', '["todos se contagian el mismo día", "quedan pocas personas sin contagiar", "aumentan los contactos", "el virus desaparece de golpe"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es quedan pocas personas sin contagiar.', '', 'h6aaad45f', 'integrado-107'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Si R₀ = 2, significa que cada caso contagia en promedio a…', '["20 personas", "0.2 personas", "2 personas", "nadie"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 2 personas.', '', 'h4e065108', 'integrado-108'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Si R₀ < 1, lo que se espera es que los casos…', '["aumenten sin control", "se queden igual para siempre", "se dupliquen", "disminuyan con el tiempo"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es disminuyan con el tiempo.', '', 'h1e035d4e', 'integrado-109'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Aislarse y reducir contactos frena la propagación porque…', '["hay menos oportunidades de contagio", "el virus se vuelve más fuerte", "aumenta R₀", "crece la población"]'::jsonb, 0, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es hay menos oportunidades de contagio.', '', 'h4fd18e5c', 'integrado-110'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Si la tasa de crecimiento es negativa, la cantidad…', '["crece más rápido", "disminuye", "se duplica", "se queda igual"]'::jsonb, 1, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es disminuye.', '', 'hf779eb64', 'integrado-111'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Un tiempo de duplicación más corto significa que el crecimiento es…', '["más lento", "igual", "más rápido", "negativo"]'::jsonb, 2, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es más rápido.', '', 'hb3e3394b', 'integrado-112'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Con el modelo N = 100 · 2ᵗ, cuando t = 2, N vale…', '["200", "102", "100", "400"]'::jsonb, 3, '', 1, 'MEDIUM', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 400.', '', 'ha2869d0b', 'integrado-113'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Con el modelo N = 500(1.10)ᵗ, cuando t = 1, N vale…', '["550", "510", "600", "50"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 550.', '', 'hd04a94b6', 'integrado-114'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'La secuencia 100, 150, 200, 250 es crecimiento lineal. El siguiente término es…', '["350", "300", "500", "275"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 300.', '', 'hd562dd59', 'integrado-115'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'La secuencia 100, 200, 400 es crecimiento exponencial. El siguiente término es…', '["600", "500", "800", "1,000"]'::jsonb, 2, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es 800.', '', 'h3cfc7341', 'integrado-116'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'En una red de contactos, una persona muy conectada acelera la propagación porque…', '["conoce a nadie", "frena los contagios", "reduce los contactos", "puede contagiar a muchas personas"]'::jsonb, 3, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es puede contagiar a muchas personas.', '', 'h863e7616', 'integrado-117'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'La diferencia principal entre crecimiento y propagación es que…', '["el crecimiento mide cuánto aumenta algo y la propagación cómo se difunde entre personas o lugares", "son exactamente lo mismo", "la propagación solo pasa en bancos", "el crecimiento solo pasa con virus"]'::jsonb, 0, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es el crecimiento mide cuánto aumenta algo y la propagación cómo se difunde entre personas o lugares.', '', 'h794acd23', 'integrado-118'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'MULTIPLE_CHOICE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Cuando muchas personas ya son inmunes, la propagación se frena porque…', '["hay más susceptibles", "quedan menos personas a quién contagiar", "aumenta R₀", "el virus se duplica"]'::jsonb, 1, '', 1, 'HARD', null, 'Repasa Crecimiento vs. Propagación: la respuesta correcta es quedan menos personas a quién contagiar.', '', 'h8ee67c5a', 'integrado-119'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', 'El conjunto vacío ∅ es subconjunto de cualquier conjunto.', '["Verdadero", "Falso"]'::jsonb, 0, '', 1, 'EASY', null, 'Por definición, ∅ ⊆ A para todo conjunto A.', '', 'h1510cb93', 'integrado-120'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'Un árbol con n vértices tiene exactamente n − 1 aristas.', '["Verdadero", "Falso"]'::jsonb, 0, '', 1, 'EASY', null, 'Sin ciclos y conexo: siempre n − 1 aristas.', '', 'h8ff9b977', 'integrado-121'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', 'En ax² + bx + c = 0, el coeficiente a puede valer cero y seguir siendo cuadrática.', '["Verdadero", "Falso"]'::jsonb, 1, '', 1, 'EASY', null, 'Si a = 0 se vuelve lineal.', '', 'h33e235e4', 'integrado-122'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Si el discriminante D es negativo, la ecuación tiene dos soluciones reales.', '["Verdadero", "Falso"]'::jsonb, 1, '', 1, 'EASY', null, 'D < 0: ninguna solución real.', '', 'h91921ba4', 'integrado-123'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', 'En interés compuesto, los intereses ya ganados también generan interés.', '["Verdadero", "Falso"]'::jsonb, 0, '', 1, 'EASY', null, 'Esa es su diferencia clave contra el simple.', '', 'he3b06442', 'integrado-124')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'TRUE_FALSE', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Si R₀ < 1, los casos de una propagación tienden a disminuir.', '["Verdadero", "Falso"]'::jsonb, 0, '', 1, 'EASY', null, 'Cada caso contagia en promedio a menos de una persona.', '', 'hf9e76643', 'integrado-125'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Teoría de Conjuntos', 'Operaciones y cardinalidad', '', '¿Cuál es la cardinalidad del conjunto {2, 4, 6, 8}? Escribe solo el número.', '[]'::jsonb, null, '4', 2, 'MEDIUM', null, 'Cuenta los elementos: 2, 4, 6 y 8 son cuatro.', '', 'he88aa76f', 'integrado-126'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Teoría de Grafos', 'Vértices, aristas y árboles', '', 'A un vértice le llegan 5 aristas. ¿Cuál es su grado? Escribe solo el número.', '[]'::jsonb, null, '5', 2, 'MEDIUM', null, 'El grado es el número de aristas que llegan al vértice.', '', 'hcf79f96a', 'integrado-127'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Ecuaciones Cuadráticas', 'Soluciones y factorización', '', '¿Cuál es la raíz positiva de x² − 16 = 0? Escribe solo el número.', '[]'::jsonb, null, '4', 2, 'MEDIUM', null, 'x² = 16, así que x = 4 o x = −4.', '', 'hca9fbdac', 'integrado-128'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Fórmula General', 'Discriminante y fórmula general', '', 'Calcula el discriminante de x² + 4x + 4 = 0. Escribe solo el número.', '[]'::jsonb, null, '0', 2, 'MEDIUM', null, 'D = 16 − 16 = 0: una solución repetida.', '', 'h5ab61afa', 'integrado-129'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Interés Simple y Compuesto', 'Interés y capital', '', '¿Cuánto interés simple generan $1,000 al 10% en 1 año? Escribe solo el número.', '[]'::jsonb, null, '100|$100|100 pesos', 2, 'MEDIUM', null, 'I = 1000 × 0.10 × 1 = 100.', '', 'h74a4848', 'integrado-130'),
((select id from public.library_banks where slug = 'banco-madre-parcial'), 'SHORT_ANSWER', 'Matemáticas', 'Crecimiento vs. Propagación', 'Modelos de crecimiento', '', 'Empiezas con 50 y la cantidad se duplica 3 veces. ¿Con cuánto terminas? Escribe solo el número.', '[]'::jsonb, null, '400', 2, 'MEDIUM', null, '50 → 100 → 200 → 400.', '', 'hcc721e3', 'integrado-131')
on conflict (bank_id, source_key) where source_key is not null do nothing;
-- Aritmética básica (100): 100 reactivos
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Suma y resta', '', '¿Cuánto es 48 + (27)?', '["85", "−75", "65", "75"]'::jsonb, 3, '', 1, 'EASY', null, 'Se suman con su signo: 48 + (27) = 75.', '', 'hb5d8dc16', 'aritmetica-basica-001'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Suma y resta', '', '¿Cuánto es 125 + (68)?', '["203", "183", "−193", "193"]'::jsonb, 3, '', 1, 'EASY', null, 'Se suman con su signo: 125 + (68) = 193.', '', 'h6b620ac7', 'aritmetica-basica-002'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Suma y resta', '', '¿Cuánto es -35 + (80)?', '["55", "45", "−45", "35"]'::jsonb, 1, '', 1, 'EASY', null, 'Se suman con su signo: -35 + (80) = 45.', '', 'h59fabd9e', 'aritmetica-basica-003'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Multiplicación', '', '¿Cuánto es (96) × (-54)?', '["42", "−5088", "−5184", "5184"]'::jsonb, 2, '', 1, 'EASY', null, 'Se multiplican los valores y se aplica la ley de signos: el resultado es -5184.', '', 'h5a9770c3', 'aritmetica-basica-004'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Multiplicación', '', '¿Cuánto es (-72) × (-28)?', '["−2016", "2088", "−100", "2016"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se multiplican los valores y se aplica la ley de signos: el resultado es 2016.', '', 'h24b3024b', 'aritmetica-basica-005'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Multiplicación', '', '¿Cuánto es (144) × (36)?', '["180", "5328", "−5184", "5184"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se multiplican los valores y se aplica la ley de signos: el resultado es 5184.', '', 'h1de4c200', 'aritmetica-basica-006'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'División', '', '¿Cuánto es -108 ÷ (-9)?', '["14", "9", "12", "−12"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Porque 12 × (-9) = -108.', '', 'hd19778f9', 'aritmetica-basica-007'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'División', '', '¿Cuánto es -18 ÷ (6)?', '["−3", "−1", "−6", "3"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Porque -3 × (6) = -18.', '', 'h36820119', 'aritmetica-basica-008'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Números enteros', 'Valor absoluto', '', '¿Cuál es el valor absoluto de 55?', '["65", "55", "57", "−55"]'::jsonb, 1, '', 3, 'HARD', null, 'El valor absoluto es la distancia al cero, siempre no negativa.', '', 'h24856371', 'aritmetica-basica-009'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'SHORT_ANSWER', 'Aritmética', 'Números enteros', 'Valor absoluto', '', '¿Cuál es el valor absoluto de -144?', '[]'::jsonb, null, '144', 3, 'HARD', null, 'El valor absoluto es la distancia al cero, siempre no negativa.', '', 'h5ad8e64d', 'aritmetica-basica-010'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 3 + 4 × 5', '["33", "28", "19", "23"]'::jsonb, 3, '', 1, 'EASY', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h2f410ab2', 'aritmetica-basica-011'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: (3 + 4) × 5', '["31", "40", "45", "35"]'::jsonb, 3, '', 1, 'EASY', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'hd9c740c3', 'aritmetica-basica-012'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 20 − 12 ÷ 4', '["17", "27", "13", "22"]'::jsonb, 0, '', 1, 'EASY', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'ha8c2a4b6', 'aritmetica-basica-013'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 2 × (6 + 3) − 5', '["13", "9", "18", "23"]'::jsonb, 0, '', 1, 'EASY', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'hfd599cc9', 'aritmetica-basica-014'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 18 ÷ 3 + 4 × 2', '["19", "24", "10", "14"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h465d752f', 'aritmetica-basica-015'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 5 + 2² × 3', '["27", "22", "13", "17"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h24bdda22', 'aritmetica-basica-016'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: (10 − 4)² ÷ 9', '["9", "14", "0", "4"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h443ee9ae', 'aritmetica-basica-017'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 7 × 3 − 2 × 4 + 6', '["19", "29", "15", "24"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h3a45a4c5', 'aritmetica-basica-018'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 48 ÷ (4 + 4) + 3²', '["11", "15", "20", "25"]'::jsonb, 1, '', 3, 'HARD', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'h9c3dbe2b', 'aritmetica-basica-019'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'TRUE_FALSE', 'Aritmética', 'Orden de operaciones', 'Jerarquía de operaciones', '', 'Calcula: 100 − 5 × (8 − 3) + 12 ÷ 3 Afirmación: el resultado es 79. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Primero paréntesis y potencias, luego multiplicaciones y divisiones, al final sumas y restas.', '', 'he743a6b4', 'aritmetica-basica-020'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Suma de fracciones', '', '¿Cuánto es 1/2 + 1/3?', '["5/6", "2/3", "1/6", "1"]'::jsonb, 0, '', 1, 'EASY', null, 'Se busca un denominador común, se suman los numeradores y se simplifica.', '', 'hf850d8f5', 'aritmetica-basica-021'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Resta de fracciones', '', '¿Cuánto es 3/4 − 1/8?', '["3/4", "5/8", "7/8", "1/2"]'::jsonb, 1, '', 1, 'EASY', null, 'Se convierte a denominador común y se restan los numeradores.', '', 'hedfe0fe5', 'aritmetica-basica-022'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Multiplicación de fracciones', '', '¿Cuánto es 5/6 × 1/3?', '["17/45", "5/18", "7/6", "7/36"]'::jsonb, 1, '', 1, 'EASY', null, 'Se multiplican numeradores entre sí y denominadores entre sí; luego se simplifica.', '', 'h4ab9bd29', 'aritmetica-basica-023'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Suma de fracciones', '', '¿Cuánto es 2/5 + 3/10?', '["3/25", "7/10", "13/15", "8/15"]'::jsonb, 1, '', 1, 'EASY', null, 'Se busca un denominador común, se suman los numeradores y se simplifica.', '', 'he56226a9', 'aritmetica-basica-024'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Resta de fracciones', '', '¿Cuánto es 7/8 − 1/4?', '["9/8", "1/2", "3/4", "5/8"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se convierte a denominador común y se restan los numeradores.', '', 'haf2fa769', 'aritmetica-basica-025')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Multiplicación de fracciones', '', '¿Cuánto es 3/5 × 2/3?', '["19/15", "19/60", "1/2", "2/5"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se multiplican numeradores entre sí y denominadores entre sí; luego se simplifica.', '', 'h56635267', 'aritmetica-basica-026'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Suma de fracciones', '', '¿Cuánto es 4/9 + 2/3?', '["17/18", "10/9", "8/27", "23/18"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se busca un denominador común, se suman los numeradores y se simplifica.', '', 'h7a3deae0', 'aritmetica-basica-027'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Resta de fracciones', '', '¿Cuánto es 5/12 − 1/6?', '["7/12", "1/8", "1/4", "3/8"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se convierte a denominador común y se restan los numeradores.', '', 'h1ecd4694', 'aritmetica-basica-028'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Fracciones', 'Multiplicación de fracciones', '', '¿Cuánto es 9/10 × 3/5?', '["137/300", "27/50", "3/2", "16/25"]'::jsonb, 1, '', 3, 'HARD', null, 'Se multiplican numeradores entre sí y denominadores entre sí; luego se simplifica.', '', 'hd7e06c5c', 'aritmetica-basica-029'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'SHORT_ANSWER', 'Aritmética', 'Fracciones', 'Suma de fracciones', '', '¿Cuánto es 11/15 + 2/5?', '[]'::jsonb, null, '17/15', 3, 'HARD', null, 'Se busca un denominador común, se suman los numeradores y se simplifica.', '', 'h364b467d', 'aritmetica-basica-030'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Suma de decimales', '', '¿Cuánto es 2,5 + 1,75?', '["4,75", "4,25", "4", "4,375"]'::jsonb, 1, '', 1, 'EASY', null, 'Se alinean los puntos decimales y se suma por columnas.', '', 'h11f7e0d4', 'aritmetica-basica-031'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Resta de decimales', '', '¿Cuánto es 12,4 − 3,65?', '["8,5", "9,25", "16,05", "8,75"]'::jsonb, 3, '', 1, 'EASY', null, 'Se alinean los puntos decimales y se resta por columnas.', '', 'h435f76cc', 'aritmetica-basica-032'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Suma de decimales', '', '¿Cuánto es 0,8 + 0,45?', '["1", "1,25", "0,36", "1,75"]'::jsonb, 1, '', 1, 'EASY', null, 'Se alinean los puntos decimales y se suma por columnas.', '', 'hedc3e451', 'aritmetica-basica-033'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Resta de decimales', '', '¿Cuánto es 7,25 − 2,5?', '["9,75", "4,5", "4,75", "5,25"]'::jsonb, 2, '', 1, 'EASY', null, 'Se alinean los puntos decimales y se resta por columnas.', '', 'h30b9375c', 'aritmetica-basica-034'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Suma de decimales', '', '¿Cuánto es 15,6 + 4,35?', '["67,86", "20,45", "19,7", "19,95"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se alinean los puntos decimales y se suma por columnas.', '', 'h644488e8', 'aritmetica-basica-035'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Resta de decimales', '', '¿Cuánto es 3,2 − 1,6?', '["2,1", "1,35", "1,6", "4,8"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se alinean los puntos decimales y se resta por columnas.', '', 'h4c537de3', 'aritmetica-basica-036'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Suma de decimales', '', '¿Cuánto es 9,75 + 2,25?', '["12,5", "11,75", "21,938", "12"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se alinean los puntos decimales y se suma por columnas.', '', 'h814f020e', 'aritmetica-basica-037'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Resta de decimales', '', '¿Cuánto es 0,125 − 0,375?', '["0,5", "−0,25", "0,25", "−0,5"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se alinean los puntos decimales y se resta por columnas.', '', 'h6fdeb10e', 'aritmetica-basica-038'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Decimales', 'Suma de decimales', '', '¿Cuánto es 18,5 + 6,75?', '["25,25", "124,875", "25", "25,75"]'::jsonb, 0, '', 3, 'HARD', null, 'Se alinean los puntos decimales y se suma por columnas.', '', 'hd57930d0', 'aritmetica-basica-039'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'TRUE_FALSE', 'Aritmética', 'Decimales', 'Resta de decimales', '', '¿Cuánto es 4,8 − 2,4? Afirmación: el resultado es 2,4. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se alinean los puntos decimales y se resta por columnas.', '', 'h4cee778a', 'aritmetica-basica-040'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 20% de 150?', '["40", "120", "30", "25"]'::jsonb, 2, '', 1, 'EASY', null, '20% equivale a 0,2; se multiplica por 150.', '', 'he506ab9c', 'aritmetica-basica-041'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 15% de 200?', '["40", "170", "30", "25"]'::jsonb, 2, '', 1, 'EASY', null, '15% equivale a 0,15; se multiplica por 200.', '', 'h73df431c', 'aritmetica-basica-042'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 25% de 480?', '["120", "115", "130", "360"]'::jsonb, 0, '', 1, 'EASY', null, '25% equivale a 0,25; se multiplica por 480.', '', 'hf93d3327', 'aritmetica-basica-043'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 10% de 350?', '["315", "45", "30", "35"]'::jsonb, 3, '', 1, 'EASY', null, '10% equivale a 0,1; se multiplica por 350.', '', 'h5fab0f1d', 'aritmetica-basica-044'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 30% de 90?', '["63", "22", "37", "27"]'::jsonb, 3, '', 2, 'MEDIUM', null, '30% equivale a 0,3; se multiplica por 90.', '', 'h490ae650', 'aritmetica-basica-045'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 5% de 1200?', '["1140", "70", "55", "60"]'::jsonb, 3, '', 2, 'MEDIUM', null, '5% equivale a 0,05; se multiplica por 1200.', '', 'h70f146bc', 'aritmetica-basica-046'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 40% de 250?', '["150", "95", "100", "110"]'::jsonb, 2, '', 2, 'MEDIUM', null, '40% equivale a 0,4; se multiplica por 250.', '', 'hefc0a27f', 'aritmetica-basica-047'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 12% de 500?', '["440", "55", "60", "70"]'::jsonb, 2, '', 2, 'MEDIUM', null, '12% equivale a 0,12; se multiplica por 500.', '', 'h67c134dc', 'aritmetica-basica-048'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 75% de 160?', '["120", "130", "40", "115"]'::jsonb, 0, '', 3, 'HARD', null, '75% equivale a 0,75; se multiplica por 160.', '', 'h940b0fc7', 'aritmetica-basica-049'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'SHORT_ANSWER', 'Aritmética', 'Porcentajes', 'Porcentaje de una cantidad', '', '¿Cuánto es el 8% de 625?', '[]'::jsonb, null, '50', 3, 'HARD', null, '8% equivale a 0,08; se multiplica por 625.', '', 'h2e965cd9', 'aritmetica-basica-050')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 3 cuadernos cuestan $12, ¿cuánto cuestan 5 cuadernos al mismo precio?', '["13", "20", "17", "27"]'::jsonb, 1, '', 1, 'EASY', null, 'Cada cuaderno cuesta $4; se multiplica por 5.', '', 'h3f510e16', 'aritmetica-basica-051'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 4 cuadernos cuestan $20, ¿cuánto cuestan 7 cuadernos al mismo precio?', '["42", "35", "27", "28"]'::jsonb, 1, '', 1, 'EASY', null, 'Cada cuaderno cuesta $5; se multiplica por 7.', '', 'h17e3cf98', 'aritmetica-basica-052'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 5 cuadernos cuestan $35, ¿cuánto cuestan 9 cuadernos al mismo precio?', '["44", "56", "70", "63"]'::jsonb, 3, '', 1, 'EASY', null, 'Cada cuaderno cuesta $7; se multiplica por 9.', '', 'h46340081', 'aritmetica-basica-053'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 2 cuadernos cuestan $14, ¿cuánto cuestan 11 cuadernos al mismo precio?', '["70", "84", "77", "25"]'::jsonb, 2, '', 1, 'EASY', null, 'Cada cuaderno cuesta $7; se multiplica por 11.', '', 'hdcc938a4', 'aritmetica-basica-054'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 6 cuadernos cuestan $42, ¿cuánto cuestan 10 cuadernos al mismo precio?', '["63", "52", "70", "77"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Cada cuaderno cuesta $7; se multiplica por 10.', '', 'hd81264e8', 'aritmetica-basica-055'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 8 cuadernos cuestan $56, ¿cuánto cuestan 13 cuadernos al mismo precio?', '["69", "84", "91", "98"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Cada cuaderno cuesta $7; se multiplica por 13.', '', 'hd1f1bcb2', 'aritmetica-basica-056'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 9 cuadernos cuestan $72, ¿cuánto cuestan 15 cuadernos al mismo precio?', '["127", "87", "120", "113"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Cada cuaderno cuesta $8; se multiplica por 15.', '', 'h75dcdc93', 'aritmetica-basica-057'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 12 cuadernos cuestan $96, ¿cuánto cuestan 20 cuadernos al mismo precio?', '["153", "160", "167", "116"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Cada cuaderno cuesta $8; se multiplica por 20.', '', 'h50c1d81f', 'aritmetica-basica-058'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 7 cuadernos cuestan $49, ¿cuánto cuestan 16 cuadernos al mismo precio?', '["105", "119", "65", "112"]'::jsonb, 3, '', 3, 'HARD', null, 'Cada cuaderno cuesta $7; se multiplica por 16.', '', 'hd3d8d1d6', 'aritmetica-basica-059'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'TRUE_FALSE', 'Aritmética', 'Razones y proporciones', 'Regla de tres directa', '', 'Si 15 cuadernos cuestan $120, ¿cuánto cuestan 25 cuadernos al mismo precio? Afirmación: el resultado es 200. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Cada cuaderno cuesta $8; se multiplica por 25.', '', 'h23c004d8', 'aritmetica-basica-060'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 2^5?', '["34", "10", "30", "32"]'::jsonb, 3, '', 1, 'EASY', null, '2^5 significa multiplicar 2 por sí mismo 5 veces.', '', 'hc216a34a', 'aritmetica-basica-061'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 3^4?', '["84", "12", "78", "81"]'::jsonb, 3, '', 1, 'EASY', null, '3^4 significa multiplicar 3 por sí mismo 4 veces.', '', 'hc2172f8a', 'aritmetica-basica-062'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 5^3?', '["120", "15", "125", "130"]'::jsonb, 2, '', 1, 'EASY', null, '5^3 significa multiplicar 5 por sí mismo 3 veces.', '', 'hc218482b', 'aritmetica-basica-063'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 10^3?', '["1010", "1000", "990", "30"]'::jsonb, 1, '', 1, 'EASY', null, '10^3 significa multiplicar 10 por sí mismo 3 veces.', '', 'h4c067b7', 'aritmetica-basica-064'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 4^3?', '["68", "64", "60", "12"]'::jsonb, 1, '', 2, 'MEDIUM', null, '4^3 significa multiplicar 4 por sí mismo 3 veces.', '', 'hc217bbca', 'aritmetica-basica-065'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 2^8?', '["256", "254", "16", "258"]'::jsonb, 0, '', 2, 'MEDIUM', null, '2^8 significa multiplicar 2 por sí mismo 8 veces.', '', 'hc216a3ad', 'aritmetica-basica-066'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 3^5?', '["15", "240", "246", "243"]'::jsonb, 3, '', 2, 'MEDIUM', null, '3^5 significa multiplicar 3 por sí mismo 5 veces.', '', 'hc2172fab', 'aritmetica-basica-067'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 6^2?', '["42", "36", "30", "12"]'::jsonb, 1, '', 2, 'MEDIUM', null, '6^2 significa multiplicar 6 por sí mismo 2 veces.', '', 'hc218d46b', 'aritmetica-basica-068'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 7^3?', '["21", "343", "336", "350"]'::jsonb, 1, '', 3, 'HARD', null, '7^3 significa multiplicar 7 por sí mismo 3 veces.', '', 'hc21960ed', 'aritmetica-basica-069'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'SHORT_ANSWER', 'Aritmética', 'Potencias', 'Potencia de un número', '', '¿Cuánto es 2^10?', '[]'::jsonb, null, '1024', 3, 'HARD', null, '2^10 significa multiplicar 2 por sí mismo 10 veces.', '', 'h4eaf9d6', 'aritmetica-basica-070'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √49?', '["9", "14", "7", "5"]'::jsonb, 2, '', 1, 'EASY', null, 'Porque 7² = 49.', '', 'hd4adaa0c', 'aritmetica-basica-071'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √81?', '["11", "7", "9", "18"]'::jsonb, 2, '', 1, 'EASY', null, 'Porque 9² = 81.', '', 'hd4adba08', 'aritmetica-basica-072'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √121?', '["13", "22", "11", "9"]'::jsonb, 2, '', 1, 'EASY', null, 'Porque 11² = 121.', '', 'h6a612713', 'aritmetica-basica-073'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √144?', '["12", "10", "14", "24"]'::jsonb, 0, '', 1, 'EASY', null, 'Porque 12² = 144.', '', 'h6a612ff8', 'aritmetica-basica-074'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √169?', '["11", "26", "13", "15"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Porque 13² = 169.', '', 'h6a61391f', 'aritmetica-basica-075')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √225?', '["15", "30", "13", "17"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Porque 15² = 225.', '', 'h6a61b3f8', 'aritmetica-basica-076'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √256?', '["16", "14", "32", "18"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Porque 16² = 256.', '', 'h6a61c0dc', 'aritmetica-basica-077'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √324?', '["16", "36", "20", "18"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Porque 18² = 324.', '', 'h6a624038', 'aritmetica-basica-078'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √400?', '["22", "20", "40", "18"]'::jsonb, 1, '', 3, 'HARD', null, 'Porque 20² = 400.', '', 'h6a62c393', 'aritmetica-basica-079'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'TRUE_FALSE', 'Aritmética', 'Raíces', 'Raíz cuadrada exacta', '', '¿Cuánto es √625? Afirmación: el resultado es 25. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Porque 25² = 625.', '', 'h84c8d7de', 'aritmetica-basica-080'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Máximo común divisor', '', '¿Cuál es el máximo común divisor de 12 y 18?', '["36", "6", "7", "12"]'::jsonb, 1, '', 1, 'EASY', null, 'Es el mayor número que divide exactamente a ambos.', '', 'hac293c2c', 'aritmetica-basica-081'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Mínimo común múltiplo', '', '¿Cuál es el mínimo común múltiplo de 20 y 30?', '["30", "60", "72", "600"]'::jsonb, 1, '', 1, 'EASY', null, 'Es el menor múltiplo positivo común a ambos números.', '', 'hf59819b9', 'aritmetica-basica-082'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Máximo común divisor', '', '¿Cuál es el máximo común divisor de 24 y 36?', '["12", "13", "72", "24"]'::jsonb, 0, '', 1, 'EASY', null, 'Es el mayor número que divide exactamente a ambos.', '', 'h325f92cf', 'aritmetica-basica-083'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Mínimo común múltiplo', '', '¿Cuál es el mínimo común múltiplo de 15 y 25?', '["37", "75", "87", "375"]'::jsonb, 1, '', 1, 'EASY', null, 'Es el menor múltiplo positivo común a ambos números.', '', 'h8a397101', 'aritmetica-basica-084'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Máximo común divisor', '', '¿Cuál es el máximo común divisor de 18 y 27?', '["9", "10", "54", "18"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Es el mayor número que divide exactamente a ambos.', '', 'h7a06acd2', 'aritmetica-basica-085'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Mínimo común múltiplo', '', '¿Cuál es el mínimo común múltiplo de 40 y 60?', '["132", "60", "2400", "120"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Es el menor múltiplo positivo común a ambos números.', '', 'hce1bd03e', 'aritmetica-basica-086'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Máximo común divisor', '', '¿Cuál es el máximo común divisor de 28 y 42?', '["84", "28", "14", "15"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Es el mayor número que divide exactamente a ambos.', '', 'h66488990', 'aritmetica-basica-087'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Mínimo común múltiplo', '', '¿Cuál es el mínimo común múltiplo de 36 y 48?', '["1728", "144", "156", "72"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Es el menor múltiplo positivo común a ambos números.', '', 'hafb76069', 'aritmetica-basica-088'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Múltiplos y divisores', 'Máximo común divisor', '', '¿Cuál es el máximo común divisor de 45 y 75?', '["15", "30", "225", "16"]'::jsonb, 0, '', 3, 'HARD', null, 'Es el mayor número que divide exactamente a ambos.', '', 'h57dd8a35', 'aritmetica-basica-089'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'SHORT_ANSWER', 'Aritmética', 'Múltiplos y divisores', 'Mínimo común múltiplo', '', '¿Cuál es el mínimo común múltiplo de 84 y 126?', '[]'::jsonb, null, '252', 3, 'HARD', null, 'Es el menor múltiplo positivo común a ambos números.', '', 'h148c3939', 'aritmetica-basica-090'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos centímetros hay en 3,5 metros?', '["345", "700", "360", "350"]'::jsonb, 3, '', 1, 'EASY', null, '1 m = 100 cm; 3,5 × 100 = 350 cm.', '', 'h9533e324', 'aritmetica-basica-091'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos metros hay en 2,4 kilómetros?', '["2395", "4800", "2410", "2400"]'::jsonb, 3, '', 1, 'EASY', null, '1 km = 1000 m; 2,4 × 1000 = 2400 m.', '', 'h6b58199e', 'aritmetica-basica-092'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos gramos hay en 1,75 kilogramos?', '["1760", "1745", "1750", "3500"]'::jsonb, 2, '', 1, 'EASY', null, '1 kg = 1000 g; 1,75 × 1000 = 1750 g.', '', 'h5daba4d3', 'aritmetica-basica-093'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos mililitros hay en 2,5 litros?', '["2510", "2500", "5000", "2495"]'::jsonb, 1, '', 1, 'EASY', null, '1 L = 1000 mL; 2,5 × 1000 = 2500 mL.', '', 'h6fea02a1', 'aritmetica-basica-094'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos minutos hay en 3,5 horas?', '["205", "220", "210", "420"]'::jsonb, 2, '', 2, 'MEDIUM', null, '1 h = 60 min; 3,5 × 60 = 210 min.', '', 'hd41c0e89', 'aritmetica-basica-095'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Perímetro, área y volumen', '', 'Un rectángulo mide 12 cm de largo y 7 cm de ancho. ¿Cuál es su área en cm²?', '["168", "84", "79", "94"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Área = largo × ancho = 12 × 7 = 84 cm².', '', 'h270b02fd', 'aritmetica-basica-096'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Perímetro, área y volumen', '', 'Un cuadrado tiene lado de 15 m. ¿Cuál es su perímetro en metros?', '["60", "120", "55", "70"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Perímetro = 4 × 15 = 60 m.', '', 'hb8d3f31', 'aritmetica-basica-097'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Perímetro, área y volumen', '', '¿Cuántos segundos hay en 2 horas y 15 minutos?', '["8095", "8100", "16200", "8110"]'::jsonb, 1, '', 2, 'MEDIUM', null, '2 h = 7200 s y 15 min = 900 s; en total 8100 s.', '', 'h6770539a', 'aritmetica-basica-098'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'MULTIPLE_CHOICE', 'Aritmética', 'Medidas y conversiones', 'Perímetro, área y volumen', '', 'Una caja mide 4 m × 3 m × 2 m. ¿Cuál es su volumen en m³?', '["34", "48", "24", "19"]'::jsonb, 2, '', 3, 'HARD', null, 'Volumen = 4 × 3 × 2 = 24 m³.', '', 'he3f76c2f', 'aritmetica-basica-099'),
((select id from public.library_banks where slug = 'aritmetica-basica'), 'TRUE_FALSE', 'Aritmética', 'Medidas y conversiones', 'Conversión de unidades', '', '¿Cuántos litros son 4500 mililitros? Afirmación: el resultado es 9/2. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se divide entre 1000: 4500 mL = 4,5 L.', '', 'hb1ea91b3', 'aritmetica-basica-100')
on conflict (bank_id, source_key) where source_key is not null do nothing;
-- Álgebra básica (100): 100 reactivos
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El doble de un número aumentado en 5 se expresa como:', '["2(x + 5)", "2x + 5", "x² + 5", "2x − 5"]'::jsonb, 1, '', 1, 'EASY', null, 'El doble es 2x y aumentado en 5 suma 5.', '', 'h36818a1c', 'algebra-basica-001'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'La mitad de un número disminuida en 3 se expresa como:', '["2x − 3", "(x − 3)/2", "x/2 + 3", "x/2 − 3"]'::jsonb, 3, '', 1, 'EASY', null, 'La mitad es x/2 y disminuida en 3 resta 3.', '', 'he849d268', 'algebra-basica-002'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El cuadrado de la suma de un número y 4 se expresa como:', '["x² + 16", "2(x + 4)", "x² + 4", "(x + 4)²"]'::jsonb, 3, '', 1, 'EASY', null, 'Primero se suma x + 4 y luego se eleva al cuadrado.', '', 'h1dc58fec', 'algebra-basica-003'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El triple de la diferencia entre un número y 7 se expresa como:', '["3(x − 7)", "3x + 7", "x − 21", "3x − 7"]'::jsonb, 0, '', 1, 'EASY', null, 'La diferencia es x − 7 y se multiplica por 3.', '', 'h9e280845', 'algebra-basica-004'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'La suma de los cuadrados de dos números se expresa como:', '["(x + y)²", "2x + 2y", "x² + y²", "xy²"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Cada número se eleva al cuadrado y se suman.', '', 'h6f3aa5e5', 'algebra-basica-005'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El producto de un número por su consecutivo se expresa como:', '["x(x − 1)", "x(x + 1)", "x² + x²", "2x + 1"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'El consecutivo de x es x + 1.', '', 'hd34ce18b', 'algebra-basica-006'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'La quinta parte de un número más su triple se expresa como:', '["5x + 3x", "(x + 3)/5", "x/5 + 3x", "x/5 + x/3"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'La quinta parte es x/5 y el triple es 3x.', '', 'hd8110793', 'algebra-basica-007'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El cubo de un número disminuido en el doble del mismo número:', '["3x − 2x", "x³ − 2x", "(x − 2)³", "x³ − x/2"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'El cubo es x³ y el doble es 2x.', '', 'hf75dfcea', 'algebra-basica-008'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'La raíz cuadrada de un número aumentada en 9 se expresa como:', '["√(x + 9)", "x² + 9", "√x + 9", "9√x"]'::jsonb, 2, '', 3, 'HARD', null, 'La raíz es √x y se le suman 9.', '', 'h8bfb4853', 'algebra-basica-009'),
((select id from public.library_banks where slug = 'algebra-basica'), 'SHORT_ANSWER', 'Álgebra', 'Lenguaje algebraico', 'Traducción a expresión algebraica', '', 'El cociente entre el doble de un número y 6 se expresa como:', '[]'::jsonb, null, '2x/6', 3, 'HARD', null, 'El doble 2x se divide entre 6.', '', 'h7703cdbe', 'algebra-basica-010'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 4, ¿cuánto vale 2x + 3?', '["16", "11", "21", "6"]'::jsonb, 1, '', 1, 'EASY', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h8ff63d82', 'algebra-basica-011'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 6, ¿cuánto vale x² − 5?', '["36", "31", "26", "41"]'::jsonb, 1, '', 1, 'EASY', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h1b9dd0cd', 'algebra-basica-012'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 9, ¿cuánto vale 3x − 7?', '["30", "20", "15", "25"]'::jsonb, 1, '', 1, 'EASY', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h2ce51c73', 'algebra-basica-013'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 5, ¿cuánto vale x² + 2x?', '["45", "40", "35", "30"]'::jsonb, 2, '', 1, 'EASY', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h61a5891a', 'algebra-basica-014'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 3, ¿cuánto vale 4x²?', '["31", "46", "41", "36"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h89887df7', 'algebra-basica-015'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 7, ¿cuánto vale (x + 2)(x − 2)?', '["55", "50", "40", "45"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'hc2e34d0', 'algebra-basica-016'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 4, ¿cuánto vale x³ − x?', '["70", "60", "55", "65"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h389a6ccf', 'algebra-basica-017'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 6 y y = 4, ¿cuánto vale 5x − 2y?', '["26", "18", "32", "22"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se sustituyen x y y y se respeta el orden de operaciones.', '', 'h48af6b69', 'algebra-basica-018'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 4, ¿cuánto vale 2x² + 3x − 1?', '["43", "53", "38", "48"]'::jsonb, 0, '', 3, 'HARD', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'hd4069a0f', 'algebra-basica-019'),
((select id from public.library_banks where slug = 'algebra-basica'), 'TRUE_FALSE', 'Álgebra', 'Valor numérico', 'Sustitución', '', 'Si x = 8, ¿cuánto vale (x − 3)² + 2x? Afirmación: el resultado es 41. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se sustituye x por su valor y se respeta el orden de operaciones.', '', 'h2ca4ebb3', 'algebra-basica-020'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (3x + 5) + (2x − 7)', '["5x + 12", "5x − 2", "6x − 2", "x − 2"]'::jsonb, 1, '', 1, 'EASY', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'h5a4053ab', 'algebra-basica-021'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (7x − 4) − (3x + 6)', '["10x − 10", "4x + 2", "4x − 10", "4x − 2"]'::jsonb, 2, '', 1, 'EASY', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'h8a7502b5', 'algebra-basica-022'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: 2x(x + 5)', '["2x + 10", "x² + 10x", "2x² + 10x", "2x² + 5x"]'::jsonb, 2, '', 1, 'EASY', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'he368cbf3', 'algebra-basica-023'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (x + 3)(x + 4)', '["x² + 7x + 7", "x² + 12", "x² + 7x + 12", "2x + 7"]'::jsonb, 2, '', 1, 'EASY', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'hd197372f', 'algebra-basica-024'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (2x − 1)(x + 6)', '["2x² + 11x − 6", "3x + 5", "2x² + 11x + 6", "2x² + 5x − 6"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'h5d38e88', 'algebra-basica-025')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: 5x² − 3x + 2x² + 7x', '["3x² + 4x", "7x² + 4x", "7x² − 4x", "7x⁴ + 4x"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'h895489fd', 'algebra-basica-026'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: −3(x − 4)', '["3x + 12", "−3x + 4", "−3x + 12", "−3x − 12"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'h3fb59994', 'algebra-basica-027'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (x² + 5x) ÷ x', '["x² + 5", "x + 5x", "5x", "x + 5"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'hf00ffee2', 'algebra-basica-028'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (4x³ − 8x²) ÷ 4x', '["x² − 2x", "x³ − 2x", "4x² − 2x", "x² − 8x"]'::jsonb, 0, '', 3, 'HARD', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'he2d7d1a7', 'algebra-basica-029'),
((select id from public.library_banks where slug = 'algebra-basica'), 'SHORT_ANSWER', 'Álgebra', 'Operaciones con polinomios', 'Suma, resta, multiplicación y división', '', 'Simplifica: (3x + 2)(3x − 2)', '[]'::jsonb, null, '9x² − 4', 3, 'HARD', null, 'Se agrupan términos semejantes y se aplican las leyes de los signos y de los exponentes.', '', 'hfc9dfd19', 'algebra-basica-030'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (x + 6)²', '["x² + 36", "2x + 12", "x² + 12x + 36", "x² + 6x + 36"]'::jsonb, 2, '', 1, 'EASY', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'hc471f04', 'algebra-basica-031'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (x − 5)²', '["x² + 10x + 25", "x² − 10x + 25", "x² − 25", "x² − 5x + 25"]'::jsonb, 1, '', 1, 'EASY', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'h71c3d82a', 'algebra-basica-032'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (2x + 3)²', '["2x² + 12x + 9", "4x² + 9", "4x² + 6x + 9", "4x² + 12x + 9"]'::jsonb, 3, '', 1, 'EASY', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'h58420433', 'algebra-basica-033'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (x + 8)(x − 8)', '["x² + 64", "x² − 16x − 64", "2x − 64", "x² − 64"]'::jsonb, 3, '', 1, 'EASY', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'hfdbcdfe7', 'algebra-basica-034'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (3x − 4)²', '["6x² − 24x + 16", "9x² + 24x + 16", "9x² − 16", "9x² − 24x + 16"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'haa009abc', 'algebra-basica-035'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (x + 2)³', '["x³ + 8", "x³ + 2x² + 4x + 8", "3x + 6", "x³ + 6x² + 12x + 8"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'hc470e01', 'algebra-basica-036'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (a + b)(a − b) es igual a:', '["a² − b²", "2a − 2b", "a² + b²", "a² − 2ab − b²"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'h1e40e4d2', 'algebra-basica-037'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (5x + 1)²', '["25x² + 5x + 1", "25x² + 10x + 1", "10x² + 10x + 1", "25x² + 1"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'h1d077a54', 'algebra-basica-038'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (x − 9)(x + 9)', '["x² − 81", "2x − 81", "x² + 81", "x² − 18x − 81"]'::jsonb, 0, '', 3, 'HARD', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'ha9a71329', 'algebra-basica-039'),
((select id from public.library_banks where slug = 'algebra-basica'), 'TRUE_FALSE', 'Álgebra', 'Productos notables', 'Binomio al cuadrado y conjugados', '', 'Desarrolla: (4x − 3)(4x + 3) Afirmación: el resultado es 16x² − 9. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se aplica el producto notable correspondiente: cuadrado del primero, doble producto y cuadrado del segundo (o diferencia de cuadrados).', '', 'h720bb0dc', 'algebra-basica-040'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² + 7x + 12', '["(x + 2)(x + 6)", "(x − 3)(x − 4)", "(x + 7)(x + 12)", "(x + 3)(x + 4)"]'::jsonb, 3, '', 1, 'EASY', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h26802474', 'algebra-basica-041'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² − 9', '["(x − 9)(x + 1)", "(x − 3)²", "x(x − 9)", "(x − 3)(x + 3)"]'::jsonb, 3, '', 1, 'EASY', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'hdd07c317', 'algebra-basica-042'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: 6x + 9', '["6(x + 3)", "3(2x + 9)", "3(2x + 3)", "9(6x + 1)"]'::jsonb, 2, '', 1, 'EASY', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h3e6984b4', 'algebra-basica-043'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² − 5x + 6', '["(x + 2)(x + 3)", "(x − 1)(x − 6)", "(x − 5)(x + 6)", "(x − 2)(x − 3)"]'::jsonb, 3, '', 1, 'EASY', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h2c396acc', 'algebra-basica-044'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² + 10x + 25', '["(x + 5)²", "(x + 5)(x − 5)", "(x − 5)²", "(x + 25)²"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h931d4942', 'algebra-basica-045'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: 4x² − 16', '["(4x − 16)(x + 1)", "(2x − 4)²", "4(x − 2)(x + 2)", "4(x² − 16)"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'hcc0c719', 'algebra-basica-046'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² + 3x − 10', '["(x − 5)(x + 2)", "(x + 5)(x − 2)", "(x + 10)(x − 1)", "(x + 3)(x − 10)"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h52e5df5', 'algebra-basica-047'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: 10x² + 15x', '["5x(2x + 3)", "5(2x² + 3x)", "5x(2x + 15)", "10x(x + 15)"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'ha2bc64b6', 'algebra-basica-048'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: x² − 12x + 36', '["(x − 12)²", "(x − 6)²", "(x − 6)(x + 6)", "(x + 6)²"]'::jsonb, 1, '', 3, 'HARD', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h2f4ff8ad', 'algebra-basica-049'),
((select id from public.library_banks where slug = 'algebra-basica'), 'SHORT_ANSWER', 'Álgebra', 'Factorización', 'Factor común, trinomios y diferencia de cuadrados', '', 'Factoriza: 2x² + 8x + 6', '[]'::jsonb, null, '2(x + 1)(x + 3)', 3, 'HARD', null, 'Se busca el factor común o dos números cuyo producto y suma coincidan con el trinomio.', '', 'h86e28dda', 'algebra-basica-050')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 2x + 3 = 11', '["−4", "6", "4", "2"]'::jsonb, 2, '', 1, 'EASY', null, 'Se despeja: 2x = 8 y x = 4.', '', 'h60dc6a71', 'algebra-basica-051'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 3x − 5 = 16', '["9", "−7", "7", "5"]'::jsonb, 2, '', 1, 'EASY', null, 'Se despeja: 3x = 21 y x = 7.', '', 'h96bb8900', 'algebra-basica-052'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 5x + 10 = 40', '["6", "4", "8", "−6"]'::jsonb, 0, '', 1, 'EASY', null, 'Se despeja: 5x = 30 y x = 6.', '', 'h98a4b9e4', 'algebra-basica-053'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 4x − 7 = 21', '["7", "9", "5", "−7"]'::jsonb, 0, '', 1, 'EASY', null, 'Se despeja: 4x = 28 y x = 7.', '', 'h20c28f9f', 'algebra-basica-054'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 7x + 2 = 44', '["6", "8", "−6", "4"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se despeja: 7x = 42 y x = 6.', '', 'hf956cc7b', 'algebra-basica-055'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: -3x + 9 = 0', '["−3", "5", "3", "1"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se despeja: -3x = -9 y x = 3.', '', 'hb74a0413', 'algebra-basica-056'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 6x − 4 = 32', '["6", "−6", "8", "4"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se despeja: 6x = 36 y x = 6.', '', 'h247c8060', 'algebra-basica-057'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 8x + 5 = 69', '["10", "8", "6", "−8"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se despeja: 8x = 64 y x = 8.', '', 'h85b2fbe6', 'algebra-basica-058'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 9x − 11 = 43', '["8", "−6", "4", "6"]'::jsonb, 3, '', 3, 'HARD', null, 'Se despeja: 9x = 54 y x = 6.', '', 'h85a270f3', 'algebra-basica-059'),
((select id from public.library_banks where slug = 'algebra-basica'), 'TRUE_FALSE', 'Álgebra', 'Ecuaciones lineales', 'Despeje de una incógnita', '', 'Resuelve: 12x + 7 = 103 Afirmación: el resultado es 8. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se despeja: 12x = 96 y x = 8.', '', 'haff0c04b', 'algebra-basica-060'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 5 y x − y = 1, ¿cuánto vale x?', '["5", "3", "1", "2"]'::jsonb, 1, '', 1, 'EASY', null, 'Sumando ambas ecuaciones se elimina y: 2x = 6, así x = 3.', '', 'h7788f7a1', 'algebra-basica-061'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 6 y x − y = 4, ¿cuánto vale x?', '["1", "4", "6", "5"]'::jsonb, 3, '', 1, 'EASY', null, 'Sumando ambas ecuaciones se elimina y: 2x = 10, así x = 5.', '', 'h6328925', 'algebra-basica-062'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 10 y x − y = -2, ¿cuánto vale x?', '["10", "4", "−2", "6"]'::jsonb, 1, '', 1, 'EASY', null, 'Sumando ambas ecuaciones se elimina y: 2x = 8, así x = 4.', '', 'h8ab0bf7b', 'algebra-basica-063'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 10 y x − y = 4, ¿cuánto vale x?', '["7", "3", "10", "4"]'::jsonb, 0, '', 1, 'EASY', null, 'Sumando ambas ecuaciones se elimina y: 2x = 14, así x = 7.', '', 'h76f00530', 'algebra-basica-064'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 10 y x − y = -6, ¿cuánto vale x?', '["10", "2", "−6", "8"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Sumando ambas ecuaciones se elimina y: 2x = 4, así x = 2.', '', 'hd618477f', 'algebra-basica-065'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 13 y x − y = 5, ¿cuánto vale x?', '["9", "5", "13", "4"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Sumando ambas ecuaciones se elimina y: 2x = 18, así x = 9.', '', 'h8c1da9b4', 'algebra-basica-066'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 11 y x − y = 1, ¿cuánto vale x?', '["6", "1", "5", "11"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Sumando ambas ecuaciones se elimina y: 2x = 12, así x = 6.', '', 'h947e4aae', 'algebra-basica-067'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 12 y x − y = 8, ¿cuánto vale x?', '["2", "12", "10", "8"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Sumando ambas ecuaciones se elimina y: 2x = 20, así x = 10.', '', 'h6e8f6436', 'algebra-basica-068'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 15 y x − y = 1, ¿cuánto vale x?', '["1", "8", "7", "15"]'::jsonb, 1, '', 3, 'HARD', null, 'Sumando ambas ecuaciones se elimina y: 2x = 16, así x = 8.', '', 'hecedf8b2', 'algebra-basica-069'),
((select id from public.library_banks where slug = 'algebra-basica'), 'SHORT_ANSWER', 'Álgebra', 'Sistemas de ecuaciones', 'Método de suma y resta', '', 'Si x + y = 17 y x − y = 7, ¿cuánto vale x?', '[]'::jsonb, null, '12', 3, 'HARD', null, 'Sumando ambas ecuaciones se elimina y: 2x = 24, así x = 12.', '', 'ha411bba', 'algebra-basica-070'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 2x + 4 > 12', '["x > 4", "x > 2", "x > 8", "x < 4"]'::jsonb, 0, '', 1, 'EASY', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h5f320478', 'algebra-basica-071'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 3x − 6 ≤ 9', '["x ≤ 15", "x ≥ 5", "x ≤ 3", "x ≤ 5"]'::jsonb, 3, '', 1, 'EASY', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h33a14c7e', 'algebra-basica-072'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: −2x > 10', '["x < 5", "x < −5", "x > −5", "x > 5"]'::jsonb, 1, '', 1, 'EASY', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h7e65f149', 'algebra-basica-073'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: x + 7 ≥ 15', '["x ≥ 7", "x ≥ 22", "x ≤ 8", "x ≥ 8"]'::jsonb, 3, '', 1, 'EASY', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'ha676eab3', 'algebra-basica-074'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 5x < 35', '["x > 7", "x < 7", "x < 30", "x < 5"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h57b3eb7f', 'algebra-basica-075')
on conflict (bank_id, source_key) where source_key is not null do nothing;
insert into public.library_questions (bank_id, qtype, subject, topic, subtopic, unit, question, options, correct_index, correct_text, points, difficulty, timer_seconds, feedback, prerequisite, content_hash, source_key) values
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 4x − 8 ≥ 20', '["x ≥ 3", "x ≥ 7", "x ≤ 7", "x ≥ 28"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h31d26e6b', 'algebra-basica-076'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: −3x + 9 < 0', '["x < −3", "x < 3", "x > 3", "x > −3"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'hf29568fb', 'algebra-basica-077'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: x/2 + 3 > 8', '["x > 10", "x > 16", "x < 10", "x > 5"]'::jsonb, 0, '', 2, 'MEDIUM', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'hdad5499b', 'algebra-basica-078'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 6 − x ≤ 2', '["x ≤ 4", "x ≥ −4", "x ≤ 8", "x ≥ 4"]'::jsonb, 3, '', 3, 'HARD', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h1e095824', 'algebra-basica-079'),
((select id from public.library_banks where slug = 'algebra-basica'), 'TRUE_FALSE', 'Álgebra', 'Desigualdades', 'Despeje con cambio de sentido', '', 'Resuelve la desigualdad: 2(x − 3) < 14 Afirmación: el resultado es x < 10. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se despeja x como en una ecuación; si se multiplica o divide entre un número negativo, el sentido se invierte.', '', 'h6cb8739f', 'algebra-basica-080'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Soluciones por factorización', '', '¿Cuál es la solución mayor de 1x² − 5x + 6 = 0?', '["5", "−3", "3", "2"]'::jsonb, 2, '', 1, 'EASY', null, 'Las soluciones son x = 3 y x = 2; la mayor es 3.', '', 'h82189b72', 'algebra-basica-081'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Discriminante', '', '¿Cuál es el discriminante de 1x² − 7x + 12 = 0?', '["49", "11", "−7", "1"]'::jsonb, 3, '', 1, 'EASY', null, 'D = b² − 4ac = -7² − 4(1)(12) = 1.', '', 'h5d8cab3b', 'algebra-basica-082'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Suma de raíces', '', '¿Cuánto suman las raíces de 1x² + 2x − 15 = 0?', '["2", "−15", "−2", "0"]'::jsonb, 2, '', 1, 'EASY', null, 'Las raíces son 3 y -5; su suma es -2 (también −b/a).', '', 'haf46e586', 'algebra-basica-083'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Soluciones por factorización', '', '¿Cuál es la solución mayor de 1x² − 9x + 20 = 0?', '["4", "−5", "7", "5"]'::jsonb, 3, '', 1, 'EASY', null, 'Las soluciones son x = 5 y x = 4; la mayor es 5.', '', 'h7865f0e2', 'algebra-basica-084'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Discriminante', '', '¿Cuál es el discriminante de 1x² + 6x + 8 = 0?', '["14", "36", "−4", "4"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'D = b² − 4ac = 6² − 4(1)(8) = 4.', '', 'hebab22e8', 'algebra-basica-085'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Suma de raíces', '', '¿Cuánto suman las raíces de 2x² − 8x + 6 = 0?', '["−4", "6", "4", "3"]'::jsonb, 2, '', 2, 'MEDIUM', null, 'Las raíces son 3 y 1; su suma es 4 (también −b/a).', '', 'he6324c9d', 'algebra-basica-086'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Soluciones por factorización', '', '¿Cuál es la solución mayor de 1x² − 11x + 30 = 0?', '["8", "6", "5", "−6"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Las soluciones son x = 6 y x = 5; la mayor es 6.', '', 'h9112eb4c', 'algebra-basica-087'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Discriminante', '', '¿Cuál es el discriminante de 1x² + 4x − 21 = 0?', '["110", "100", "16", "92"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'D = b² − 4ac = 4² − 4(1)(-21) = 100.', '', 'h7dd0fed8', 'algebra-basica-088'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Ecuaciones cuadráticas', 'Suma de raíces', '', '¿Cuánto suman las raíces de 3x² − 12x + 9 = 0?', '["4", "−4", "3", "6"]'::jsonb, 0, '', 3, 'HARD', null, 'Las raíces son 3 y 1; su suma es 4 (también −b/a).', '', 'hf080acac', 'algebra-basica-089'),
((select id from public.library_banks where slug = 'algebra-basica'), 'SHORT_ANSWER', 'Álgebra', 'Ecuaciones cuadráticas', 'Soluciones por factorización', '', '¿Cuál es la solución mayor de 1x² − 13x + 42 = 0?', '[]'::jsonb, null, '7', 3, 'HARD', null, 'Las soluciones son x = 7 y x = 6; la mayor es 7.', '', 'h449e3411', 'algebra-basica-090'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = 2x + 1, ¿cuánto vale f(5)?', '["11", "7", "15", "21"]'::jsonb, 0, '', 1, 'EASY', null, 'Se sustituye x = 5 en la regla de la función.', '', 'h41257c2f', 'algebra-basica-091'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = x² − 3, ¿cuánto vale f(4)?', '["13", "9", "23", "17"]'::jsonb, 0, '', 1, 'EASY', null, 'Se sustituye x = 4 en la regla de la función.', '', 'h78158e37', 'algebra-basica-092'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = 5x − 7, ¿cuánto vale f(6)?', '["23", "27", "33", "19"]'::jsonb, 0, '', 1, 'EASY', null, 'Se sustituye x = 6 en la regla de la función.', '', 'hbd6fa800', 'algebra-basica-093'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = −3x + 10, ¿cuánto vale f(2)?', '["0", "8", "4", "14"]'::jsonb, 2, '', 1, 'EASY', null, 'Se sustituye x = 2 en la regla de la función.', '', 'h4be4594f', 'algebra-basica-094'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = x² + 4x, ¿cuánto vale f(3)?', '["31", "25", "17", "21"]'::jsonb, 3, '', 2, 'MEDIUM', null, 'Se sustituye x = 3 en la regla de la función.', '', 'hd71bc848', 'algebra-basica-095'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = 7x, ¿cuánto vale f(9)?', '["59", "63", "67", "73"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se sustituye x = 9 en la regla de la función.', '', 'hea99ec5c', 'algebra-basica-096'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = (x − 2)², ¿cuánto vale f(8)?', '["32", "36", "46", "40"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se sustituye x = 8 en la regla de la función.', '', 'hb98617eb', 'algebra-basica-097'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = 4x² − 1, ¿cuánto vale f(3)?', '["39", "35", "45", "31"]'::jsonb, 1, '', 2, 'MEDIUM', null, 'Se sustituye x = 3 en la regla de la función.', '', 'h63d53d88', 'algebra-basica-098'),
((select id from public.library_banks where slug = 'algebra-basica'), 'MULTIPLE_CHOICE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = −x + 15, ¿cuánto vale f(6)?', '["13", "9", "19", "5"]'::jsonb, 1, '', 3, 'HARD', null, 'Se sustituye x = 6 en la regla de la función.', '', 'h4c27f6c5', 'algebra-basica-099'),
((select id from public.library_banks where slug = 'algebra-basica'), 'TRUE_FALSE', 'Álgebra', 'Funciones', 'Evaluación de funciones', '', 'Si f(x) = 3x² + 2x, ¿cuánto vale f(4)? Afirmación: el resultado es 56. ¿Verdadero o falso?', '["Verdadero", "Falso"]'::jsonb, 0, '', 3, 'HARD', null, 'Se sustituye x = 4 en la regla de la función.', '', 'h2d750760', 'algebra-basica-100')
on conflict (bank_id, source_key) where source_key is not null do nothing;
