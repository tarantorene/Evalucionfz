-- =====================================================================
--  EVALUACIÓN DEL PERSONAL — FUNDAMETZ S.A.   (formato GCA-FOR-011 v6)
--  Script de base de datos para Supabase.
--  Ejecutar COMPLETO en: Supabase > SQL Editor > New query > Run
--  Se puede volver a ejecutar sin perder datos (usa IF NOT EXISTS).
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- TABLAS
-- ---------------------------------------------------------------------
create table if not exists ev_areas (
  id        uuid primary key default gen_random_uuid(),
  nombre    text not null unique,
  activo    boolean not null default true,
  creado    timestamptz not null default now()
);

create table if not exists ev_cargos (
  id        uuid primary key default gen_random_uuid(),
  nombre    text not null unique,
  perfil    text not null default 'OPERATIVO' check (perfil in ('ADMINISTRATIVO','OPERATIVO')),
  activo    boolean not null default true,
  creado    timestamptz not null default now()
);

-- Usuarios del sistema: ADMIN (RRHH con mantenimiento), RRHH, JEFATURA
create table if not exists ev_usuarios (
  id              uuid primary key default gen_random_uuid(),
  usuario         text not null unique,
  nombre          text not null,
  cargo           text,
  correo          text,
  rol             text not null check (rol in ('ADMIN','RRHH','JEFATURA')),
  areas           uuid[] not null default '{}',     -- áreas completas que evalúa la jefatura
  clave_hash      text not null,
  debe_cambiar    boolean not null default true,
  activo          boolean not null default true,
  intentos        int not null default 0,
  bloqueado_hasta timestamptz,
  ultimo_acceso   timestamptz,
  creado          timestamptz not null default now()
);

create table if not exists ev_sesiones (
  token      uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references ev_usuarios(id) on delete cascade,
  expira     timestamptz not null,
  creado     timestamptz not null default now()
);

create table if not exists ev_trabajadores (
  id                  uuid primary key default gen_random_uuid(),
  cedula              text not null unique,
  nombres             text not null,
  genero              text check (genero in ('M','F')),
  area_id             uuid references ev_areas(id),
  cargo_id            uuid references ev_cargos(id),
  jefatura_id         uuid references ev_usuarios(id),  -- jefe directo que califica Habilidades
  perfil              text not null default 'OPERATIVO' check (perfil in ('ADMINISTRATIVO','OPERATIVO')),
  fecha_ingreso       date,
  fecha_ingreso_cargo date,
  nivel_educacion     text check (nivel_educacion in ('POSTGRADO','PREGRADO','BACHILLERATO','BASICO')),
  titulo              text,
  exp_similar_meses   int not null default 0,   -- experiencia previa en cargos similares (otras empresas)
  exp_otra            boolean not null default false, -- tiene experiencia en actividades diferentes al cargo
  correo              text,
  activo              boolean not null default true,
  fecha_salida        date,
  creado              timestamptz not null default now(),
  actualizado         timestamptz not null default now()
);

create table if not exists ev_evaluaciones (
  id               uuid primary key default gen_random_uuid(),
  trabajador_id    uuid not null references ev_trabajadores(id) on delete cascade,
  tipo             text not null check (tipo in ('PERIODO_PRUEBA','ANUAL')),
  anio             int  not null,
  fecha            date not null,
  perfil           text not null check (perfil in ('ADMINISTRATIVO','OPERATIVO')),
  area_id          uuid references ev_areas(id),
  cargo_id         uuid references ev_cargos(id),
  jefatura_id      uuid references ev_usuarios(id),
  evaluador_nombre text,                -- nombre histórico del evaluador (importaciones)
  meses_cargo      int not null default 0,
  meses_empresa    int not null default 0,
  rrhh             jsonb not null default '{}',   -- educación, formación, experiencia, observaciones
  jefe             jsonb not null default '{}',   -- habilidades, observaciones
  p_educacion      numeric(6,2) not null default 0,
  p_formacion      numeric(6,2) not null default 0,
  p_habilidades    numeric(6,2) not null default 0,
  p_experiencia    numeric(6,2) not null default 0,
  total            numeric(6,2) not null default 0,
  resultado        text check (resultado in ('OBLIGATORIA','OPCIONAL')),
  rrhh_ok          boolean not null default false,
  rrhh_por         uuid references ev_usuarios(id),
  rrhh_fecha       timestamptz,
  jefe_ok          boolean not null default false,
  jefe_por         uuid references ev_usuarios(id),
  jefe_fecha       timestamptz,
  cerrada          boolean not null default false,
  cerrada_por      uuid references ev_usuarios(id),
  cerrada_fecha    timestamptz,
  -- Seguimiento de eficacia (1er trimestre del año siguiente)
  seguimiento      jsonb not null default '{}',
  origen           text not null default 'SISTEMA',
  creado           timestamptz not null default now(),
  actualizado      timestamptz not null default now(),
  unique (trabajador_id, tipo, anio)
);
create index if not exists ev_eval_anio_idx on ev_evaluaciones(anio);
create index if not exists ev_eval_area_idx on ev_evaluaciones(area_id);

create table if not exists ev_parametros (
  clave text primary key,
  valor jsonb not null
);

create table if not exists ev_auditoria (
  id      bigserial primary key,
  fecha   timestamptz not null default now(),
  usuario text,
  accion  text not null,
  detalle jsonb
);

-- ---------------------------------------------------------------------
-- SEGURIDAD: nadie lee las tablas directamente. Todo pasa por funciones
-- que validan la sesión y el rol (RLS activo y sin políticas).
-- ---------------------------------------------------------------------
alter table ev_areas        enable row level security;
alter table ev_cargos       enable row level security;
alter table ev_usuarios     enable row level security;
alter table ev_sesiones     enable row level security;
alter table ev_trabajadores enable row level security;
alter table ev_evaluaciones enable row level security;
alter table ev_parametros   enable row level security;
alter table ev_auditoria    enable row level security;
revoke all on ev_areas, ev_cargos, ev_usuarios, ev_sesiones, ev_trabajadores,
              ev_evaluaciones, ev_parametros, ev_auditoria from anon, authenticated;

-- ---------------------------------------------------------------------
-- DATOS INICIALES
-- ---------------------------------------------------------------------
insert into ev_parametros(clave, valor) values
  ('umbral_administrativo', '75'),
  ('umbral_operativo',      '50'),
  ('dias_prueba',           '90'),
  ('dias_aviso',            '15'),
  ('horas_sesion',          '10'),
  ('empresa',               '"FUNDAMETZ S.A."'),
  ('logo_url',              '""'),
  ('codigo_formato',        '"GCA-FOR-011"'),
  ('version_formato',       '"6"'),
  ('fecha_formato',         '"Noviembre/2022"'),
  ('jefe_rrhh',             '""')
on conflict (clave) do nothing;

-- Usuario inicial: admin / Fundametz2026*  (el sistema obliga a cambiarla)
insert into ev_usuarios(usuario, nombre, rol, clave_hash, debe_cambiar)
values ('admin', 'ADMINISTRADOR RRHH', 'ADMIN', extensions.crypt('Fundametz2026*', extensions.gen_salt('bf')), true)
on conflict (usuario) do nothing;

-- ---------------------------------------------------------------------
-- FUNCIONES INTERNAS (no accesibles desde la app)
-- ---------------------------------------------------------------------
create or replace function _ev_plantilla() returns jsonb language sql immutable as $$
  select '{
    "ADMINISTRATIVO": {
      "edu":  {"POSTGRADO":25, "PREGRADO":20, "BACHILLERATO":15, "BASICO":null},
      "form": {"f1":10, "f2":5, "f3":5, "f4":5},
      "hab":  {"h1":5, "h2":5, "h3":10, "h4":5},
      "exp":  {"MAS5":25, "DE2A5":20, "MENOS2":15, "DIFERENTE":10}
    },
    "OPERATIVO": {
      "edu":  {"POSTGRADO":null, "PREGRADO":null, "BACHILLERATO":25, "BASICO":20},
      "form": {"f1":10, "f2":5, "f3":10, "f4":null},
      "hab":  {"h1":10, "h2":5, "h3":5, "h4":5},
      "exp":  {"MAS5":25, "DE2A5":20, "MENOS2":15, "DIFERENTE":10}
    }
  }'::jsonb
$$;

create or replace function _ev_hoy() returns date language sql stable as $$
  select (now() at time zone 'America/Guayaquil')::date
$$;

create or replace function _ev_param(p_clave text) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select valor from ev_parametros where clave = p_clave
$$;

create or replace function _ev_num(p jsonb) returns numeric language plpgsql immutable as $$
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) = 'number' then return (p #>> '{}')::numeric; end if;
  if nullif(trim(p #>> '{}'), '') is null then return null; end if;
  return replace(p #>> '{}', ',', '.')::numeric;
exception when others then return null;
end $$;

create or replace function _ev_meses(p_desde date, p_hasta date) returns int language sql immutable as $$
  select case when p_desde is null or p_hasta is null or p_hasta < p_desde then 0
              else (extract(year from age(p_hasta, p_desde)) * 12 + extract(month from age(p_hasta, p_desde)))::int end
$$;

create or replace function _ev_sugerir_exp(p_meses int, p_otra boolean) returns text language sql immutable as $$
  select case when p_meses > 60 then 'MAS5'
              when p_meses >= 24 then 'DE2A5'
              when p_meses = 0 and p_otra then 'DIFERENTE'
              else 'MENOS2' end
$$;

create or replace function _ev_sesion(p_token uuid) returns ev_usuarios
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios;
begin
  select us.* into u
    from ev_sesiones s join ev_usuarios us on us.id = s.usuario_id
   where s.token = p_token and s.expira > now() and us.activo;
  if not found then raise exception 'SESION_EXPIRADA'; end if;
  return u;
end $$;

create or replace function _ev_rol(u ev_usuarios, p_roles text[]) returns void language plpgsql as $$
begin
  if not (u.rol = any(p_roles)) then
    raise exception 'SIN_PERMISO: su perfil (%) no puede realizar esta acción', u.rol;
  end if;
end $$;

create or replace function _ev_log(p_usuario text, p_accion text, p_detalle jsonb) returns void
language sql security definer set search_path = public as $$
  insert into ev_auditoria(usuario, accion, detalle) values (p_usuario, p_accion, p_detalle)
$$;

create or replace function _ev_puede_ver(u ev_usuarios, p_area uuid, p_jefatura uuid) returns boolean
language sql stable as $$
  select u.rol in ('ADMIN','RRHH') or p_jefatura = u.id or p_area = any(u.areas)
$$;

-- Recalcula puntajes y resultado de una evaluación
create or replace function _ev_recalc(p_id uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  e ev_evaluaciones; pe jsonb; k text; mx numeric; v numeric; um numeric;
  edu numeric := 0; frm numeric := 0; hab numeric := 0; ex numeric := 0; tot numeric;
begin
  select * into e from ev_evaluaciones where id = p_id;
  pe := _ev_plantilla() -> e.perfil;

  mx := _ev_num(pe -> 'edu' -> (e.rrhh ->> 'edu_opcion'));
  if mx is not null then
    edu := greatest(0, least(mx, coalesce(_ev_num(e.rrhh -> 'edu_puntaje'), 0)));
  end if;

  for k in select jsonb_object_keys(pe -> 'form') loop
    mx := _ev_num(pe -> 'form' -> k);
    if mx is not null then
      frm := frm + greatest(0, least(mx, coalesce(_ev_num(e.rrhh -> 'form' -> k), 0)));
    end if;
  end loop;

  for k in select jsonb_object_keys(pe -> 'hab') loop
    mx := _ev_num(pe -> 'hab' -> k);
    if mx is not null then
      hab := hab + greatest(0, least(mx, coalesce(_ev_num(e.jefe -> 'hab' -> k), 0)));
    end if;
  end loop;

  ex := coalesce(_ev_num(pe -> 'exp' -> (e.rrhh ->> 'exp_opcion')), 0);
  tot := edu + frm + hab + ex;
  um := _ev_num(_ev_param(case when e.perfil = 'ADMINISTRATIVO' then 'umbral_administrativo' else 'umbral_operativo' end));

  update ev_evaluaciones set
    p_educacion = edu, p_formacion = frm, p_habilidades = hab, p_experiencia = ex, total = tot,
    resultado = case when e.rrhh_ok and e.jefe_ok then
                  case when tot < um then 'OBLIGATORIA' else 'OPCIONAL' end end
  where id = p_id;
end $$;

-- Crea una evaluación (o devuelve la existente) con datos sugeridos
create or replace function _ev_crear(p_trab uuid, p_tipo text, p_fecha date) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare t ev_trabajadores; pe jsonb; nid uuid; mc int; me int; opc text;
begin
  select * into t from ev_trabajadores where id = p_trab;
  if not found then raise exception 'El trabajador no existe'; end if;
  if p_tipo not in ('PERIODO_PRUEBA','ANUAL') then raise exception 'Tipo de evaluación no válido'; end if;

  if p_tipo = 'PERIODO_PRUEBA' then
    select id into nid from ev_evaluaciones where trabajador_id = p_trab and tipo = 'PERIODO_PRUEBA' limit 1;
  else
    select id into nid from ev_evaluaciones where trabajador_id = p_trab and tipo = 'ANUAL' and anio = extract(year from p_fecha)::int;
  end if;
  if nid is not null then return nid; end if;

  mc := _ev_meses(coalesce(t.fecha_ingreso_cargo, t.fecha_ingreso), p_fecha);
  me := _ev_meses(t.fecha_ingreso, p_fecha);
  pe := _ev_plantilla() -> t.perfil;
  opc := t.nivel_educacion;
  if opc is not null and _ev_num(pe -> 'edu' -> opc) is null then
    opc := case when t.perfil = 'OPERATIVO' then 'BACHILLERATO' else null end;  -- operativo con título superior = máximo
  end if;

  insert into ev_evaluaciones(trabajador_id, tipo, anio, fecha, perfil, area_id, cargo_id, jefatura_id,
                              meses_cargo, meses_empresa, rrhh)
  values (p_trab, p_tipo, extract(year from p_fecha)::int, p_fecha, t.perfil, t.area_id, t.cargo_id, t.jefatura_id,
          mc, me,
          jsonb_build_object('edu_opcion', opc,
                             'edu_puntaje', _ev_num(pe -> 'edu' -> opc),
                             'form', '{}'::jsonb,
                             'exp_opcion', _ev_sugerir_exp(mc + coalesce(t.exp_similar_meses, 0), t.exp_otra)))
  returning id into nid;
  perform _ev_recalc(nid);
  return nid;
end $$;

-- ---------------------------------------------------------------------
-- FUNCIONES PÚBLICAS (las llama la aplicación)
-- ---------------------------------------------------------------------

-- LOGIN: devuelve {ok, token, usuario} o {ok:false, error}
create or replace function ev_login(p_usuario text, p_clave text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; t uuid; h int;
begin
  select * into u from ev_usuarios where lower(usuario) = lower(trim(p_usuario));
  if not found or not u.activo then
    perform pg_sleep(0.4);
    return jsonb_build_object('ok', false, 'error', 'Usuario o clave incorrectos');
  end if;
  if u.bloqueado_hasta is not null and u.bloqueado_hasta > now() then
    return jsonb_build_object('ok', false, 'error', 'Usuario bloqueado por intentos fallidos. Intente después de las '
           || to_char(u.bloqueado_hasta at time zone 'America/Guayaquil', 'HH24:MI'));
  end if;
  if u.clave_hash <> crypt(p_clave, u.clave_hash) then
    update ev_usuarios set intentos = intentos + 1,
           bloqueado_hasta = case when intentos + 1 >= 5 then now() + interval '15 minutes' end
     where id = u.id;
    perform _ev_log(u.usuario, 'LOGIN_FALLIDO', null);
    return jsonb_build_object('ok', false, 'error', 'Usuario o clave incorrectos');
  end if;

  h := coalesce(_ev_num(_ev_param('horas_sesion')), 10)::int;
  delete from ev_sesiones where expira < now();
  insert into ev_sesiones(usuario_id, expira) values (u.id, now() + make_interval(hours => h)) returning token into t;
  update ev_usuarios set intentos = 0, bloqueado_hasta = null, ultimo_acceso = now() where id = u.id;
  perform _ev_log(u.usuario, 'LOGIN', null);
  return jsonb_build_object('ok', true, 'token', t);
end $$;

create or replace function ev_logout(p_token uuid) returns void
language sql security definer set search_path = public as $$
  delete from ev_sesiones where token = p_token
$$;

create or replace function ev_cambiar_clave(p_token uuid, p_actual text, p_nueva text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios;
begin
  u := _ev_sesion(p_token);
  if u.clave_hash <> crypt(p_actual, u.clave_hash) then raise exception 'La clave actual no es correcta'; end if;
  if length(coalesce(p_nueva, '')) < 8 or p_nueva !~ '[0-9]' or p_nueva !~ '[A-Za-z]' then
    raise exception 'La nueva clave debe tener al menos 8 caracteres, con letras y números';
  end if;
  if p_nueva = p_actual then raise exception 'La nueva clave debe ser diferente a la actual'; end if;
  update ev_usuarios set clave_hash = crypt(p_nueva, gen_salt('bf')), debe_cambiar = false where id = u.id;
  perform _ev_log(u.usuario, 'CAMBIO_CLAVE', null);
  return jsonb_build_object('ok', true);
end $$;

-- Catálogos y datos del usuario conectado
create or replace function ev_catalogos(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; r jsonb;
begin
  u := _ev_sesion(p_token);
  r := jsonb_build_object(
    'yo', jsonb_build_object('id', u.id, 'usuario', u.usuario, 'nombre', u.nombre, 'rol', u.rol,
                             'cargo', u.cargo, 'areas', to_jsonb(u.areas), 'debe_cambiar', u.debe_cambiar),
    'plantilla', _ev_plantilla(),
    'hoy', _ev_hoy(),
    'parametros', (select coalesce(jsonb_object_agg(clave, valor), '{}') from ev_parametros),
    'areas', (select coalesce(jsonb_agg(to_jsonb(a) order by a.nombre), '[]') from ev_areas a),
    'cargos', (select coalesce(jsonb_agg(to_jsonb(c) order by c.nombre), '[]') from ev_cargos c),
    'jefaturas', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre, 'rol', x.rol,
                                   'areas', to_jsonb(x.areas), 'activo', x.activo) order by x.nombre), '[]')
                    from ev_usuarios x where x.rol = 'JEFATURA')
  );
  if u.rol = 'ADMIN' then
    r := r || jsonb_build_object('usuarios',
      (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'usuario', x.usuario, 'nombre', x.nombre,
              'cargo', x.cargo, 'correo', x.correo, 'rol', x.rol, 'areas', to_jsonb(x.areas), 'activo', x.activo,
              'debe_cambiar', x.debe_cambiar, 'ultimo_acceso', x.ultimo_acceso,
              'bloqueado', (x.bloqueado_hasta is not null and x.bloqueado_hasta > now()),
              'a_cargo', (select count(*) from ev_trabajadores t where t.jefatura_id = x.id and t.activo))
              order by x.rol, x.nombre), '[]') from ev_usuarios x));
  end if;
  return r;
end $$;

-- ---------- MANTENIMIENTO ----------
create or replace function ev_guardar_area(p_token uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; nid uuid;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  if nullif(trim(p ->> 'nombre'), '') is null then raise exception 'El nombre del área es obligatorio'; end if;
  if nullif(p ->> 'id', '') is null then
    insert into ev_areas(nombre, activo) values (upper(trim(p ->> 'nombre')), coalesce((p ->> 'activo')::boolean, true))
    returning id into nid;
  else
    update ev_areas set nombre = upper(trim(p ->> 'nombre')), activo = coalesce((p ->> 'activo')::boolean, true)
     where id = (p ->> 'id')::uuid returning id into nid;
  end if;
  perform _ev_log(u.usuario, 'GUARDAR_AREA', p);
  return nid;
exception when unique_violation then raise exception 'Ya existe un área con ese nombre';
end $$;

create or replace function ev_guardar_cargo(p_token uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; nid uuid;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  if nullif(trim(p ->> 'nombre'), '') is null then raise exception 'El nombre del cargo es obligatorio'; end if;
  if nullif(p ->> 'id', '') is null then
    insert into ev_cargos(nombre, perfil, activo)
    values (upper(trim(p ->> 'nombre')), coalesce(p ->> 'perfil', 'OPERATIVO'), coalesce((p ->> 'activo')::boolean, true))
    returning id into nid;
  else
    update ev_cargos set nombre = upper(trim(p ->> 'nombre')), perfil = coalesce(p ->> 'perfil', perfil),
           activo = coalesce((p ->> 'activo')::boolean, true)
     where id = (p ->> 'id')::uuid returning id into nid;
  end if;
  perform _ev_log(u.usuario, 'GUARDAR_CARGO', p);
  return nid;
exception when unique_violation then raise exception 'Ya existe un cargo con ese nombre';
end $$;

create or replace function ev_guardar_usuario(p_token uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; nid uuid; ars uuid[]; cl text;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN']);
  if nullif(trim(p ->> 'usuario'), '') is null or nullif(trim(p ->> 'nombre'), '') is null then
    raise exception 'Usuario y nombre son obligatorios';
  end if;
  if coalesce(p ->> 'rol', '') not in ('ADMIN','RRHH','JEFATURA') then raise exception 'Rol no válido'; end if;
  ars := coalesce(array(select jsonb_array_elements_text(coalesce(p -> 'areas', '[]'))::uuid), '{}');
  cl := nullif(p ->> 'clave', '');
  if cl is not null and length(cl) < 8 then raise exception 'La clave debe tener al menos 8 caracteres'; end if;

  if nullif(p ->> 'id', '') is null then
    if cl is null then raise exception 'Debe asignar una clave temporal'; end if;
    insert into ev_usuarios(usuario, nombre, cargo, correo, rol, areas, clave_hash, debe_cambiar, activo)
    values (lower(trim(p ->> 'usuario')), upper(trim(p ->> 'nombre')), p ->> 'cargo', p ->> 'correo', p ->> 'rol', ars,
            crypt(cl, gen_salt('bf')), true, coalesce((p ->> 'activo')::boolean, true))
    returning id into nid;
  else
    if (p ->> 'id')::uuid = u.id and (coalesce((p ->> 'activo')::boolean, true) = false or p ->> 'rol' <> 'ADMIN') then
      raise exception 'No puede desactivar ni quitarse el rol de administrador a sí mismo';
    end if;
    update ev_usuarios set usuario = lower(trim(p ->> 'usuario')), nombre = upper(trim(p ->> 'nombre')),
           cargo = p ->> 'cargo', correo = p ->> 'correo', rol = p ->> 'rol', areas = ars,
           activo = coalesce((p ->> 'activo')::boolean, true),
           clave_hash = case when cl is null then clave_hash else crypt(cl, gen_salt('bf')) end,
           debe_cambiar = case when cl is null then debe_cambiar else true end,
           intentos = case when cl is null then intentos else 0 end,
           bloqueado_hasta = case when cl is null then bloqueado_hasta end
     where id = (p ->> 'id')::uuid returning id into nid;
    if cl is not null or coalesce((p ->> 'activo')::boolean, true) = false then
      delete from ev_sesiones where usuario_id = nid;   -- cierra sesiones abiertas
    end if;
  end if;
  perform _ev_log(u.usuario, 'GUARDAR_USUARIO', p - 'clave' || jsonb_build_object('cambio_clave', cl is not null));
  return nid;
exception when unique_violation then raise exception 'Ese nombre de usuario ya existe';
end $$;

create or replace function ev_guardar_parametros(p_token uuid, p jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; k text;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN']);
  for k in select jsonb_object_keys(p) loop
    insert into ev_parametros(clave, valor) values (k, p -> k)
    on conflict (clave) do update set valor = excluded.valor;
  end loop;
  perform _ev_log(u.usuario, 'GUARDAR_PARAMETROS', p);
end $$;

create or replace function ev_auditoria_listar(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN']);
  return (select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc), '[]')
            from (select * from ev_auditoria order by id desc limit 400) a);
end $$;

-- ---------- TRABAJADORES ----------
create or replace function ev_listar_trabajadores(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; dp int;
begin
  u := _ev_sesion(p_token);
  dp := coalesce(_ev_num(_ev_param('dias_prueba')), 90)::int;
  return (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object(
            'area', a.nombre, 'cargo', c.nombre, 'jefatura', j.nombre,
            'fin_prueba', t.fecha_ingreso + dp) order by t.nombres), '[]')
            from ev_trabajadores t
            left join ev_areas a on a.id = t.area_id
            left join ev_cargos c on c.id = t.cargo_id
            left join ev_usuarios j on j.id = t.jefatura_id
           where _ev_puede_ver(u, t.area_id, t.jefatura_id));
end $$;

create or replace function ev_guardar_trabajador(p_token uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; nid uuid;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  if nullif(trim(p ->> 'cedula'), '') is null or nullif(trim(p ->> 'nombres'), '') is null then
    raise exception 'Cédula y nombres son obligatorios';
  end if;
  if nullif(p ->> 'id', '') is null then
    insert into ev_trabajadores(cedula) values (trim(p ->> 'cedula')) returning id into nid;
  else
    nid := (p ->> 'id')::uuid;
  end if;
  update ev_trabajadores set
    cedula = trim(p ->> 'cedula'),
    nombres = upper(trim(p ->> 'nombres')),
    genero = nullif(p ->> 'genero', ''),
    area_id = nullif(p ->> 'area_id', '')::uuid,
    cargo_id = nullif(p ->> 'cargo_id', '')::uuid,
    jefatura_id = nullif(p ->> 'jefatura_id', '')::uuid,
    perfil = coalesce(nullif(p ->> 'perfil', ''), 'OPERATIVO'),
    fecha_ingreso = nullif(p ->> 'fecha_ingreso', '')::date,
    fecha_ingreso_cargo = nullif(p ->> 'fecha_ingreso_cargo', '')::date,
    nivel_educacion = nullif(p ->> 'nivel_educacion', ''),
    titulo = nullif(p ->> 'titulo', ''),
    exp_similar_meses = coalesce(_ev_num(p -> 'exp_similar_meses'), 0)::int,
    exp_otra = coalesce((p ->> 'exp_otra')::boolean, false),
    correo = nullif(p ->> 'correo', ''),
    activo = coalesce((p ->> 'activo')::boolean, true),
    fecha_salida = nullif(p ->> 'fecha_salida', '')::date,
    actualizado = now()
  where id = nid;
  perform _ev_log(u.usuario, 'GUARDAR_TRABAJADOR', jsonb_build_object('cedula', p ->> 'cedula', 'nombres', p ->> 'nombres'));
  return nid;
exception when unique_violation then raise exception 'Ya existe un trabajador con esa cédula';
end $$;

-- Importación masiva (desde CSV/Excel). p_filas = [{cedula, nombres, area, cargo, perfil, ...}]
create or replace function ev_importar_trabajadores(p_token uuid, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; f jsonb; aid uuid; cid uuid; jid uuid; perf text; n int := 0;
        nuevos int := 0; act int := 0; errores jsonb := '[]'; existe boolean; niv text;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  for f in select * from jsonb_array_elements(p_filas) loop
    n := n + 1;
    begin
      if nullif(trim(f ->> 'cedula'), '') is null or nullif(trim(f ->> 'nombres'), '') is null then
        raise exception 'cédula y nombres son obligatorios';
      end if;
      perf := case when upper(coalesce(f ->> 'perfil', '')) like 'ADMIN%' then 'ADMINISTRATIVO' else 'OPERATIVO' end;
      aid := null; cid := null; jid := null;
      if nullif(trim(f ->> 'area'), '') is not null then
        select id into aid from ev_areas where nombre = upper(trim(f ->> 'area'));
        if aid is null then insert into ev_areas(nombre) values (upper(trim(f ->> 'area'))) returning id into aid; end if;
      end if;
      if nullif(trim(f ->> 'cargo'), '') is not null then
        select id into cid from ev_cargos where nombre = upper(trim(f ->> 'cargo'));
        if cid is null then insert into ev_cargos(nombre, perfil) values (upper(trim(f ->> 'cargo')), perf) returning id into cid; end if;
      end if;
      if nullif(trim(f ->> 'jefatura'), '') is not null then
        select id into jid from ev_usuarios where upper(nombre) = upper(trim(f ->> 'jefatura')) or lower(usuario) = lower(trim(f ->> 'jefatura')) limit 1;
      end if;
      niv := upper(nullif(trim(f ->> 'nivel_educacion'), ''));
      if niv not in ('POSTGRADO','PREGRADO','BACHILLERATO','BASICO') then niv := null; end if;
      existe := exists(select 1 from ev_trabajadores where cedula = trim(f ->> 'cedula'));
      insert into ev_trabajadores(cedula, nombres, genero, area_id, cargo_id, jefatura_id, perfil, fecha_ingreso,
                                  fecha_ingreso_cargo, nivel_educacion, titulo, exp_similar_meses, exp_otra, correo, activo)
      values (trim(f ->> 'cedula'), upper(trim(f ->> 'nombres')), nullif(upper(f ->> 'genero'), ''), aid, cid, jid, perf,
              nullif(f ->> 'fecha_ingreso', '')::date, nullif(f ->> 'fecha_ingreso_cargo', '')::date, niv,
              nullif(f ->> 'titulo', ''), coalesce(_ev_num(f -> 'exp_similar_meses'), 0)::int,
              coalesce((f ->> 'exp_otra')::boolean, false), nullif(f ->> 'correo', ''),
              coalesce((f ->> 'activo')::boolean, true))
      on conflict (cedula) do update set
        nombres = excluded.nombres,
        genero = coalesce(excluded.genero, ev_trabajadores.genero),
        area_id = coalesce(excluded.area_id, ev_trabajadores.area_id),
        cargo_id = coalesce(excluded.cargo_id, ev_trabajadores.cargo_id),
        jefatura_id = coalesce(excluded.jefatura_id, ev_trabajadores.jefatura_id),
        perfil = excluded.perfil,
        fecha_ingreso = coalesce(excluded.fecha_ingreso, ev_trabajadores.fecha_ingreso),
        fecha_ingreso_cargo = coalesce(excluded.fecha_ingreso_cargo, ev_trabajadores.fecha_ingreso_cargo),
        nivel_educacion = coalesce(excluded.nivel_educacion, ev_trabajadores.nivel_educacion),
        titulo = coalesce(excluded.titulo, ev_trabajadores.titulo),
        correo = coalesce(excluded.correo, ev_trabajadores.correo),
        activo = excluded.activo,
        actualizado = now();
      if existe then act := act + 1; else nuevos := nuevos + 1; end if;
    exception when others then
      errores := errores || jsonb_build_object('fila', n, 'cedula', f ->> 'cedula', 'error', sqlerrm);
    end;
  end loop;
  perform _ev_log(u.usuario, 'IMPORTAR_TRABAJADORES', jsonb_build_object('nuevos', nuevos, 'actualizados', act));
  return jsonb_build_object('nuevos', nuevos, 'actualizados', act, 'errores', errores);
end $$;

-- ---------- EVALUACIONES ----------
create or replace function ev_listar_evaluaciones(p_token uuid, p_anio int default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios;
begin
  u := _ev_sesion(p_token);
  return (select coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object(
            'cedula', t.cedula, 'nombres', t.nombres, 'trabajador_activo', t.activo,
            'area', a.nombre, 'cargo', c.nombre,
            'evaluador', coalesce(uj.nombre, j.nombre, e.evaluador_nombre),
            'rrhh_nombre', ur.nombre) order by a.nombre, t.nombres), '[]')
            from ev_evaluaciones e
            join ev_trabajadores t on t.id = e.trabajador_id
            left join ev_areas a on a.id = e.area_id
            left join ev_cargos c on c.id = e.cargo_id
            left join ev_usuarios j on j.id = e.jefatura_id
            left join ev_usuarios uj on uj.id = e.jefe_por and uj.rol = 'JEFATURA'
            left join ev_usuarios ur on ur.id = e.rrhh_por
           where (p_anio is null or e.anio = p_anio)
             and _ev_puede_ver(u, e.area_id, e.jefatura_id));
end $$;

create or replace function ev_crear_evaluacion(p_token uuid, p_trabajador uuid, p_tipo text, p_fecha date) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; nid uuid;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  nid := _ev_crear(p_trabajador, p_tipo, coalesce(p_fecha, _ev_hoy()));
  perform _ev_log(u.usuario, 'CREAR_EVALUACION', jsonb_build_object('id', nid, 'tipo', p_tipo));
  return nid;
end $$;

-- Genera la evaluación anual para todos los activos que ya pasaron el periodo de prueba
create or replace function ev_generar_anuales(p_token uuid, p_anio int, p_fecha date) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; t record; n int := 0; dp int; f date;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  dp := coalesce(_ev_num(_ev_param('dias_prueba')), 90)::int;
  f := coalesce(p_fecha, make_date(p_anio, 12, 1));
  for t in select id from ev_trabajadores
            where activo and (fecha_ingreso is null or fecha_ingreso + dp <= f)
              and not exists (select 1 from ev_evaluaciones e where e.trabajador_id = ev_trabajadores.id
                              and e.tipo = 'ANUAL' and e.anio = p_anio)
  loop
    perform _ev_crear(t.id, 'ANUAL', f);
    n := n + 1;
  end loop;
  perform _ev_log(u.usuario, 'GENERAR_ANUALES', jsonb_build_object('anio', p_anio, 'creadas', n));
  return jsonb_build_object('creadas', n);
end $$;

-- RRHH: Educación, Formación y Experiencia
create or replace function ev_guardar_rrhh(p_token uuid, p_id uuid, p jsonb, p_completar boolean) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; e ev_evaluaciones; pe jsonb; k text; perf text; f date; t ev_trabajadores;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  select * into e from ev_evaluaciones where id = p_id for update;
  if not found then raise exception 'La evaluación no existe'; end if;
  if e.cerrada then raise exception 'La evaluación está cerrada. Solo el administrador puede reabrirla.'; end if;

  perf := coalesce(nullif(p ->> 'perfil', ''), e.perfil);
  if perf not in ('ADMINISTRATIVO','OPERATIVO') then raise exception 'Perfil no válido'; end if;
  f := coalesce(nullif(p ->> 'fecha', '')::date, e.fecha);
  pe := _ev_plantilla() -> perf;

  if coalesce(p_completar, false) then
    if _ev_num(pe -> 'edu' -> (p ->> 'edu_opcion')) is null then raise exception 'Seleccione una opción válida de Educación'; end if;
    if _ev_num(p -> 'edu_puntaje') is null then raise exception 'Ingrese el puntaje de Educación'; end if;
    for k in select jsonb_object_keys(pe -> 'form') loop
      if _ev_num(pe -> 'form' -> k) is not null and _ev_num(p -> 'form' -> k) is null then
        raise exception 'Complete todos los ítems de Formación';
      end if;
    end loop;
    if _ev_num(pe -> 'exp' -> (p ->> 'exp_opcion')) is null then raise exception 'Seleccione una opción de Experiencia'; end if;
  end if;

  select * into t from ev_trabajadores where id = e.trabajador_id;
  update ev_evaluaciones set
    perfil = perf, fecha = f, anio = extract(year from f)::int,
    meses_cargo = _ev_meses(coalesce(t.fecha_ingreso_cargo, t.fecha_ingreso), f),
    meses_empresa = _ev_meses(t.fecha_ingreso, f),
    rrhh = jsonb_build_object(
      'edu_opcion', p ->> 'edu_opcion', 'edu_puntaje', _ev_num(p -> 'edu_puntaje'),
      'edu_detalle', p ->> 'edu_detalle',
      'form', coalesce(p -> 'form', '{}'), 'exp_opcion', p ->> 'exp_opcion',
      'observaciones', p ->> 'observaciones'),
    rrhh_ok = coalesce(p_completar, false), rrhh_por = u.id, rrhh_fecha = now(), actualizado = now()
  where id = p_id;
  perform _ev_recalc(p_id);
  perform _ev_log(u.usuario, 'EVAL_RRHH', jsonb_build_object('id', p_id, 'completo', p_completar));
  return jsonb_build_object('ok', true);
end $$;

-- JEFATURA: Habilidades (exclusivo de la jefatura; RRHH y ADMIN solo la ven)
create or replace function ev_guardar_jefatura(p_token uuid, p_id uuid, p jsonb, p_completar boolean) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; e ev_evaluaciones; pe jsonb; k text;
begin
  u := _ev_sesion(p_token);
  if u.rol <> 'JEFATURA' then
    raise exception 'SIN_PERMISO: la sección Habilidades solo la califica la jefatura del trabajador';
  end if;
  select * into e from ev_evaluaciones where id = p_id for update;
  if not found then raise exception 'La evaluación no existe'; end if;
  if e.cerrada then raise exception 'La evaluación está cerrada'; end if;
  if not _ev_puede_ver(u, e.area_id, e.jefatura_id) then
    raise exception 'SIN_PERMISO: este trabajador no pertenece a su jefatura';
  end if;
  pe := _ev_plantilla() -> e.perfil;
  if coalesce(p_completar, false) then
    for k in select jsonb_object_keys(pe -> 'hab') loop
      if _ev_num(pe -> 'hab' -> k) is not null and _ev_num(p -> 'hab' -> k) is null then
        raise exception 'Califique todos los ítems de Habilidades';
      end if;
    end loop;
  end if;
  update ev_evaluaciones set
    jefe = jsonb_build_object('hab', coalesce(p -> 'hab', '{}'), 'observaciones', p ->> 'observaciones'),
    jefe_ok = coalesce(p_completar, false), jefe_por = u.id, jefe_fecha = now(), actualizado = now()
  where id = p_id;
  perform _ev_recalc(p_id);
  perform _ev_log(u.usuario, 'EVAL_JEFATURA', jsonb_build_object('id', p_id, 'completo', p_completar));
  return jsonb_build_object('ok', true);
end $$;

-- Cerrar (RRHH/ADMIN) o reabrir (solo ADMIN)
create or replace function ev_cerrar_evaluacion(p_token uuid, p_id uuid, p_cerrar boolean) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; e ev_evaluaciones;
begin
  u := _ev_sesion(p_token);
  select * into e from ev_evaluaciones where id = p_id for update;
  if not found then raise exception 'La evaluación no existe'; end if;
  if p_cerrar then
    perform _ev_rol(u, array['ADMIN','RRHH']);
    if not (e.rrhh_ok and e.jefe_ok) then raise exception 'Faltan secciones por completar (RRHH y/o Jefatura)'; end if;
    update ev_evaluaciones set cerrada = true, cerrada_por = u.id, cerrada_fecha = now() where id = p_id;
  else
    perform _ev_rol(u, array['ADMIN']);
    update ev_evaluaciones set cerrada = false, cerrada_por = null, cerrada_fecha = null where id = p_id;
  end if;
  perform _ev_recalc(p_id);
  perform _ev_log(u.usuario, case when p_cerrar then 'CERRAR_EVAL' else 'REABRIR_EVAL' end, jsonb_build_object('id', p_id));
  return jsonb_build_object('ok', true);
end $$;

create or replace function ev_eliminar_evaluacion(p_token uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; e ev_evaluaciones;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN']);
  select * into e from ev_evaluaciones where id = p_id;
  if e.cerrada then raise exception 'Reabra la evaluación antes de eliminarla'; end if;
  delete from ev_evaluaciones where id = p_id;
  perform _ev_log(u.usuario, 'ELIMINAR_EVAL', to_jsonb(e) - 'rrhh' - 'jefe');
end $$;

-- Seguimiento de eficacia de la capacitación (1er trimestre del año siguiente)
create or replace function ev_guardar_seguimiento(p_token uuid, p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios;
begin
  u := _ev_sesion(p_token); perform _ev_rol(u, array['ADMIN','RRHH']);
  update ev_evaluaciones set seguimiento = jsonb_build_object(
      'capacitacion', p ->> 'capacitacion', 'fecha', p ->> 'fecha',
      'eficaz', p ->> 'eficaz', 'comentario', p ->> 'comentario',
      'registrado_por', u.nombre, 'registrado', now()),
    actualizado = now()
  where id = p_id;
  perform _ev_log(u.usuario, 'SEGUIMIENTO', jsonb_build_object('id', p_id));
end $$;

-- Una evaluación (para refrescar en tiempo real mientras está abierta)
create or replace function ev_obtener_evaluacion(p_token uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; r jsonb; e ev_evaluaciones;
begin
  u := _ev_sesion(p_token);
  select * into e from ev_evaluaciones where id = p_id;
  if not found then return null; end if;
  if not _ev_puede_ver(u, e.area_id, e.jefatura_id) then raise exception 'SIN_PERMISO'; end if;
  select to_jsonb(x) || jsonb_build_object('rrhh_nombre', ur.nombre,
           'cedula', t.cedula, 'nombres', t.nombres, 'area', a.nombre, 'cargo', c.nombre,
           'evaluador', coalesce(case when uj.rol = 'JEFATURA' then uj.nombre end, j.nombre, x.evaluador_nombre))
    into r from ev_evaluaciones x
    join ev_trabajadores t on t.id = x.trabajador_id
    left join ev_areas a on a.id = x.area_id
    left join ev_cargos c on c.id = x.cargo_id
    left join ev_usuarios j on j.id = x.jefatura_id
    left join ev_usuarios ur on ur.id = x.rrhh_por
    left join ev_usuarios uj on uj.id = x.jefe_por
   where x.id = p_id;
  return r;
end $$;

-- Calificación anterior del mismo trabajador (guía para RRHH y Jefatura)
create or replace function ev_evaluacion_anterior(p_token uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; e ev_evaluaciones; r jsonb;
begin
  u := _ev_sesion(p_token);
  select * into e from ev_evaluaciones where id = p_id;
  if not found then raise exception 'La evaluación no existe'; end if;
  if not _ev_puede_ver(u, e.area_id, e.jefatura_id) then raise exception 'SIN_PERMISO'; end if;
  select to_jsonb(x) || jsonb_build_object('evaluador', coalesce(uj.nombre, j.nombre, x.evaluador_nombre),
                                           'cargo', c.nombre, 'area', a.nombre)
    into r
    from ev_evaluaciones x
    left join ev_usuarios uj on uj.id = x.jefe_por and uj.rol = 'JEFATURA'
    left join ev_usuarios j on j.id = x.jefatura_id
    left join ev_cargos c on c.id = x.cargo_id
    left join ev_areas a on a.id = x.area_id
   where x.trabajador_id = e.trabajador_id and x.id <> e.id
     and (x.fecha < e.fecha or (x.fecha = e.fecha and x.creado < e.creado))
   order by x.fecha desc, x.creado desc
   limit 1;
  return r;  -- null si no tiene evaluación anterior
end $$;

-- Historial completo de un trabajador
create or replace function ev_historial_trabajador(p_token uuid, p_trabajador uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; t ev_trabajadores;
begin
  u := _ev_sesion(p_token);
  select * into t from ev_trabajadores where id = p_trabajador;
  if not found or not _ev_puede_ver(u, t.area_id, t.jefatura_id) then raise exception 'SIN_PERMISO'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'tipo', e.tipo, 'anio', e.anio, 'fecha', e.fecha,
            'perfil', e.perfil, 'p_educacion', e.p_educacion, 'p_formacion', e.p_formacion,
            'p_habilidades', e.p_habilidades, 'p_experiencia', e.p_experiencia, 'total', e.total,
            'resultado', e.resultado, 'cerrada', e.cerrada) order by e.fecha), '[]')
            from ev_evaluaciones e where e.trabajador_id = p_trabajador);
end $$;

-- Trabajadores nuevos cuyo periodo de prueba termina (o terminó) sin evaluación
create or replace function ev_pendientes_prueba(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u ev_usuarios; dp int; da int; hoy date := _ev_hoy();
begin
  u := _ev_sesion(p_token);
  dp := coalesce(_ev_num(_ev_param('dias_prueba')), 90)::int;
  da := coalesce(_ev_num(_ev_param('dias_aviso')), 15)::int;
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'id', t.id, 'cedula', t.cedula, 'nombres', t.nombres, 'area', a.nombre, 'cargo', c.nombre,
            'fecha_ingreso', t.fecha_ingreso, 'fin_prueba', t.fecha_ingreso + dp,
            'dias', (t.fecha_ingreso + dp) - hoy) order by t.fecha_ingreso), '[]')
            from ev_trabajadores t
            left join ev_areas a on a.id = t.area_id
            left join ev_cargos c on c.id = t.cargo_id
           where t.activo and t.fecha_ingreso is not null
             and t.fecha_ingreso + dp <= hoy + da
             and t.fecha_ingreso >= hoy - 365
             and not exists (select 1 from ev_evaluaciones e where e.trabajador_id = t.id and e.tipo = 'PERIODO_PRUEBA')
             and _ev_puede_ver(u, t.area_id, t.jefatura_id));
end $$;

-- ---------------------------------------------------------------------
-- PERMISOS DE EJECUCIÓN
-- ---------------------------------------------------------------------
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and (p.proname like 'ev\_%' or p.proname like '\_ev\_%')
  loop
    if f.proname like 'ev\_%' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    else
      execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
