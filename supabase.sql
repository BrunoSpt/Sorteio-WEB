-- =====================================================================
-- Sorteio Online: banco de dados do amigo secreto com link único
-- Cole TUDO isto no Supabase em SQL Editor -> New query -> Run.
-- Pode rodar de novo sem problema (recria as funções, mantém os dados).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- As tabelas ficam num schema privado, que a API pública não enxerga.
-- O site só conversa com o banco pelas funções do final do arquivo.
create schema if not exists sorteio;
revoke all on schema sorteio from public, anon, authenticated;

create table if not exists sorteio.groups (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 60),
  gift_value  text check (char_length(gift_value) <= 30),
  event_date  date,
  message     text check (char_length(message) <= 300),
  admin_hash  text not null,
  blocked     jsonb not null default '[]',   -- pares [posição, posição] que não podem se tirar
  drawn_at    timestamptz,
  created_at  timestamptz not null default now()
);

create table if not exists sorteio.participants (
  id               uuid primary key default gen_random_uuid(),
  group_id         uuid not null references sorteio.groups(id) on delete cascade,
  position         int  not null,
  name             text not null check (char_length(name) between 1 and 40),
  pin_hash         text,                      -- bcrypt do PIN escolhido pela pessoa
  claimed_at       timestamptz,
  viewed_at        timestamptz,
  failed_attempts  int not null default 0,
  locked_until     timestamptz,
  target_position  int,                       -- quem esta pessoa tirou
  unique (group_id, position)
);

alter table sorteio.groups enable row level security;
alter table sorteio.participants enable row level security;
revoke all on all tables in schema sorteio from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Funções internas (não chamáveis pelo site)
-- ---------------------------------------------------------------------

create or replace function sorteio.hash_token(p_token text)
returns text language sql immutable set search_path = '' as $$
  select encode(extensions.digest(p_token, 'sha256'), 'hex');
$$;

create or replace function sorteio.is_admin(p_group uuid, p_token text)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from sorteio.groups
    where id = p_group and admin_hash = sorteio.hash_token(coalesce(p_token, ''))
  );
$$;

-- Sorteia: cada pessoa tira exatamente uma outra, ninguém tira a si mesmo,
-- e os pares bloqueados são respeitados.
create or replace function sorteio.draw(p_group uuid)
returns void language plpgsql set search_path = '' as $$
declare
  n        int;
  blocked  text[];
  perm     int[];
  i        int;
  j        int;
  tmp      int;
  ok       boolean;
  attempt  int;
begin
  select count(*) into n from sorteio.participants where group_id = p_group;
  if n < 3 then raise exception 'POUCOS_PARTICIPANTES'; end if;

  select coalesce(array_agg((p->>0) || ':' || (p->>1)) || array_agg((p->>1) || ':' || (p->>0)), '{}')
    into blocked
    from sorteio.groups g, jsonb_array_elements(g.blocked) p
   where g.id = p_group;

  for attempt in 1..50000 loop
    perm := array(select generate_series(0, n - 1));
    for i in reverse n..2 loop                       -- Fisher-Yates
      j := 1 + floor(random() * i)::int;
      tmp := perm[i]; perm[i] := perm[j]; perm[j] := tmp;
    end loop;

    ok := true;
    for i in 1..n loop
      if perm[i] = i - 1 or ((i - 1) || ':' || perm[i]) = any(blocked) then
        ok := false; exit;
      end if;
    end loop;

    if ok then
      update sorteio.participants
         set target_position = perm[position + 1], viewed_at = null
       where group_id = p_group;
      update sorteio.groups set drawn_at = now() where id = p_group;
      return;
    end if;
  end loop;

  raise exception 'SEM_SOLUCAO';
end;
$$;

revoke all on all functions in schema sorteio from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Funções públicas (chamadas pelo site via /rest/v1/rpc/...)
-- Rodam como dono do banco, mas cada uma confere o token ou o PIN.
-- ---------------------------------------------------------------------

-- Cria o grupo e já faz o sorteio. Retorna o id do grupo.
create or replace function public.sorteio_create(
  p_name text, p_value text, p_date date, p_message text,
  p_names text[], p_blocked jsonb, p_admin_token text
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  gid uuid;
  k   int;
begin
  if char_length(coalesce(p_admin_token, '')) < 20 then raise exception 'TOKEN_INVALIDO'; end if;
  if coalesce(array_length(p_names, 1), 0) < 3 then raise exception 'POUCOS_PARTICIPANTES'; end if;
  if array_length(p_names, 1) > 100 then raise exception 'MUITOS_PARTICIPANTES'; end if;
  if (select count(distinct lower(trim(x))) from unnest(p_names) x) <> array_length(p_names, 1) then
    raise exception 'NOMES_REPETIDOS';
  end if;

  insert into sorteio.groups (name, gift_value, event_date, message, admin_hash, blocked)
  values (
    coalesce(nullif(trim(p_name), ''), 'Amigo secreto'),
    nullif(trim(p_value), ''), p_date, nullif(trim(p_message), ''),
    sorteio.hash_token(p_admin_token), coalesce(p_blocked, '[]')
  ) returning id into gid;

  for k in 1..array_length(p_names, 1) loop
    insert into sorteio.participants (group_id, position, name) values (gid, k - 1, trim(p_names[k]));
  end loop;

  perform sorteio.draw(gid);
  return gid;
end;
$$;

-- Dados públicos do grupo: nomes e status, nunca o resultado.
create or replace function public.sorteio_get(p_group uuid)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'name', g.name, 'value', g.gift_value, 'date', g.event_date, 'message', g.message,
    'drawn_at', g.drawn_at,
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'name', p.name,
               'claimed', p.pin_hash is not null, 'viewed', p.viewed_at is not null)
             order by p.position)
        from sorteio.participants p where p.group_id = g.id), '[]')
  )
  from sorteio.groups g where g.id = p_group;
$$;

-- Na primeira vez, cria o PIN da pessoa. Nas outras, confere o PIN.
-- Retorna {target} ou {error, ...}. Erros de PIN não usam exception
-- para que a contagem de tentativas seja gravada.
create or replace function public.sorteio_reveal(p_group uuid, p_participant uuid, p_pin text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  p      sorteio.participants;
  target text;
begin
  if coalesce(p_pin, '') !~ '^[0-9]{4,8}$' then
    return jsonb_build_object('error', 'PIN_FORMATO');
  end if;

  select * into p from sorteio.participants
   where id = p_participant and group_id = p_group
   for update;
  if not found then return jsonb_build_object('error', 'NAO_ENCONTRADO'); end if;

  if p.locked_until is not null and p.locked_until > now() then
    return jsonb_build_object('error', 'BLOQUEADO', 'until', p.locked_until);
  end if;

  if p.pin_hash is null then
    update sorteio.participants
       set pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 8)), claimed_at = now()
     where id = p.id;
  elsif extensions.crypt(p_pin, p.pin_hash) <> p.pin_hash then
    if p.failed_attempts + 1 >= 5 then
      update sorteio.participants
         set failed_attempts = 0, locked_until = now() + interval '15 minutes'
       where id = p.id;
      return jsonb_build_object('error', 'BLOQUEADO', 'until', now() + interval '15 minutes');
    end if;
    update sorteio.participants set failed_attempts = failed_attempts + 1 where id = p.id;
    return jsonb_build_object('error', 'PIN_ERRADO', 'remaining', 5 - (p.failed_attempts + 1));
  end if;

  update sorteio.participants
     set failed_attempts = 0, locked_until = null, viewed_at = coalesce(viewed_at, now())
   where id = p.id;

  select t.name into target from sorteio.participants t
   where t.group_id = p_group and t.position = p.target_position;

  return jsonb_build_object('target', target);
end;
$$;

-- Organizador: confere se o link de organizador é válido.
create or replace function public.sorteio_admin_check(p_group uuid, p_token text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select sorteio.is_admin(p_group, p_token);
$$;

-- Organizador: libera um nome (apaga o PIN), para quando alguém escolheu o nome errado.
create or replace function public.sorteio_admin_release(p_group uuid, p_token text, p_participant uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not sorteio.is_admin(p_group, p_token) then raise exception 'NAO_AUTORIZADO'; end if;
  update sorteio.participants
     set pin_hash = null, claimed_at = null, viewed_at = null, failed_attempts = 0, locked_until = null
   where id = p_participant and group_id = p_group;
end;
$$;

-- Organizador: refaz o sorteio. Os PINs continuam valendo.
create or replace function public.sorteio_admin_redraw(p_group uuid, p_token text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not sorteio.is_admin(p_group, p_token) then raise exception 'NAO_AUTORIZADO'; end if;
  perform sorteio.draw(p_group);
end;
$$;

-- Organizador: apaga o grupo.
create or replace function public.sorteio_admin_delete(p_group uuid, p_token text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not sorteio.is_admin(p_group, p_token) then raise exception 'NAO_AUTORIZADO'; end if;
  delete from sorteio.groups where id = p_group;
end;
$$;

-- Só as funções públicas acima ficam acessíveis pelo site.
revoke all on function public.sorteio_create(text, text, date, text, text[], jsonb, text) from public;
revoke all on function public.sorteio_get(uuid) from public;
revoke all on function public.sorteio_reveal(uuid, uuid, text) from public;
revoke all on function public.sorteio_admin_check(uuid, text) from public;
revoke all on function public.sorteio_admin_release(uuid, text, uuid) from public;
revoke all on function public.sorteio_admin_redraw(uuid, text) from public;
revoke all on function public.sorteio_admin_delete(uuid, text) from public;

grant execute on function public.sorteio_create(text, text, date, text, text[], jsonb, text) to anon, authenticated;
grant execute on function public.sorteio_get(uuid) to anon, authenticated;
grant execute on function public.sorteio_reveal(uuid, uuid, text) to anon, authenticated;
grant execute on function public.sorteio_admin_check(uuid, text) to anon, authenticated;
grant execute on function public.sorteio_admin_release(uuid, text, uuid) to anon, authenticated;
grant execute on function public.sorteio_admin_redraw(uuid, text) to anon, authenticated;
grant execute on function public.sorteio_admin_delete(uuid, text) to anon, authenticated;
