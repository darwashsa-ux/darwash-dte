-- ============================================================================
-- Stock del evento (stock-evento.html)
-- Marcas de Fernando por tropa: si va a China, de qué stock sale (apto / no apto
-- por categoría) y el N° de DTE cuando lo emite. Todo aditivo: no toca tablas
-- existentes. Acceso sólo por RPC con token (mismo esquema que egreso.html).
-- APLICADO en prod el 17/12/2026. El token usa el alcance existente 'tropas_remate'
-- (remito_tokens_alcance_chk no admite alcances nuevos) y sólo valen los tokens
-- con nota 'stock del evento…' y sin 'egreso' (los links de remitos no sirven acá).
-- Correr UNA vez en el SQL Editor de Supabase (proyecto qkrrumlbvspbxjoxvxho).
-- ============================================================================

create table if not exists public.stock_evento_tropas (
  id bigserial primary key,
  remate text not null,
  grupo text not null,
  clave text not null,
  va_china boolean not null default false,
  asignacion jsonb not null default '{}'::jsonb,   -- {"VA":{"si":10,"no":5}, ...}
  nro_dte text,
  estado text not null default 'plan' check (estado in ('plan','emitido')),
  usuario text,
  updated_at timestamptz not null default now(),
  unique (remate, grupo, clave)
);
alter table public.stock_evento_tropas enable row level security;
revoke all on public.stock_evento_tropas from anon, authenticated;

create or replace function public.stock_evento_token(p_token text)
returns public.remito_tokens language plpgsql stable security definer set search_path to 'public' as $$
declare v public.remito_tokens;
begin
  v := public.remito_token_resolver(p_token, 'tropas_remate');
  if v.id is null or 'egreso' = any (v.alcance) or coalesce(v.nota,'') not like 'stock del evento%' then
    return null;
  end if;
  return v;
end $$;
revoke all on function public.stock_evento_token(text) from public, anon, authenticated;

create or replace function public.stock_evento_leer(p_token text, p_remate text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  return jsonb_build_object('ok', true, 'marcas', coalesce((
    select jsonb_agg(to_jsonb(s) - 'id' order by s.updated_at)
      from public.stock_evento_tropas s where s.remate = p_remate), '[]'::jsonb));
end $$;

create or replace function public.stock_evento_guardar(
  p_token text, p_remate text, p_grupo text, p_clave text,
  p_china boolean, p_asig jsonb, p_dte text, p_estado text, p_usuario text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens; v_dte text := nullif(btrim(coalesce(p_dte,'')),'');
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  if coalesce(p_remate,'') = '' or coalesce(p_grupo,'') = '' or p_clave is null then
    return jsonb_build_object('ok', false, 'error', 'datos_invalidos'); end if;
  if p_estado is null or p_estado not in ('plan','emitido') then
    return jsonb_build_object('ok', false, 'error', 'estado_invalido'); end if;
  if jsonb_typeof(coalesce(p_asig,'{}'::jsonb)) <> 'object' or length(coalesce(p_asig,'{}'::jsonb)::text) > 4000 then
    return jsonb_build_object('ok', false, 'error', 'asignacion_invalida'); end if;
  if v_dte is not null and v_dte !~ '^\d{9}-\d$' then
    return jsonb_build_object('ok', false, 'error', 'dte_formato'); end if;
  if p_estado = 'emitido' and v_dte is null then
    return jsonb_build_object('ok', false, 'error', 'dte_requerido'); end if;
  insert into public.stock_evento_tropas as s
         (remate, grupo, clave, va_china, asignacion, nro_dte, estado, usuario, updated_at)
  values (p_remate, p_grupo, p_clave, coalesce(p_china,false), coalesce(p_asig,'{}'::jsonb),
          v_dte, p_estado, left(p_usuario,60), now())
  on conflict (remate, grupo, clave) do update set
    va_china = excluded.va_china, asignacion = excluded.asignacion, nro_dte = excluded.nro_dte,
    estado = excluded.estado, usuario = excluded.usuario, updated_at = now();
  update public.remito_tokens set ultimo_uso = now() where id = v_tok.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.stock_evento_borrar(p_token text, p_remate text, p_grupo text, p_clave text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  delete from public.stock_evento_tropas where remate = p_remate and grupo = p_grupo and clave = p_clave;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.stock_evento_leer(text,text) from public;
revoke all on function public.stock_evento_guardar(text,text,text,text,boolean,jsonb,text,text,text) from public;
revoke all on function public.stock_evento_borrar(text,text,text,text) from public;
grant execute on function public.stock_evento_leer(text,text) to anon, authenticated;
grant execute on function public.stock_evento_guardar(text,text,text,text,boolean,jsonb,text,text,text) to anon, authenticated;
grant execute on function public.stock_evento_borrar(text,text,text,text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Token para el link de Fernando (válido 1 año, todos los remates). Ya creado: id 47.
-- Devuelve el token UNA sola vez: copialo y armá el link
--   https://darwashsa-ux.github.io/darwash-dte/stock-evento.html?t=TOKEN
-- (en la base queda sólo el hash; no lo pegues en el repo, que es público)
-- ---------------------------------------------------------------------------
with t as (select encode(extensions.gen_random_bytes(24), 'hex') as tok),
ins as (
  insert into public.remito_tokens (token_hash, alcance, remate, valido_desde, valido_hasta, activo, nota, creado_por)
  select extensions.digest(tok, 'sha256'), array['tropas_remate'], null, now(), now() + interval '1 year',
         true, 'stock del evento - Fernando', current_user
    from t
  returning id
)
select tok as token_para_el_link from t, ins;

-- ---------------------------------------------------------------------------
-- 18/12/2026 (aplicado en prod): lotes vivos del remate con la misma clave de
-- tropa que tropas_para_egreso, para mostrar la tropa lote por lote.
-- La marca guarda además asignacion._lotes = {lote_id: 'si'|'no'}.
-- ---------------------------------------------------------------------------
create or replace function public.stock_evento_lotes(p_token text, p_remate text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_tok public.remito_tokens;
  v_empresa text := case when split_part(coalesce(p_remate, ''), '/', 1) = '01.019.0.00001' then 'UT_CASARES' else 'DARWASH' end;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  return jsonb_build_object('ok', true, 'lotes', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', l.id,
             'grupo', case when coalesce(l.comprador_cuenta_auxi, '') <> '' then 'C:' || l.comprador_cuenta_auxi
                           else 'F:' || upper(regexp_replace(btrim(coalesce(l.comprador_feria, '')), '\s+', ' ', 'g')) end,
             'clave', upper(regexp_replace(btrim(coalesce(l.tropa, '')), '\s+', ' ', 'g')),
             'corral', coalesce(nullif(btrim(l.corral_definitivo), ''), nullif(btrim(l.corral_entrada), '')),
             'orden', l.orden_venta,
             'vendedor', coalesce((select min(c.razon_social) from public.remate_clientes c
                                    where c.empresa = v_empresa and c.id_cuenta_auxi = l.vendedor_cuenta_auxi
                                      and coalesce(l.vendedor_cuenta_auxi, '') <> ''), l.vendedor_feria),
             'sigla', coalesce(l.categoria_sigla, '?'),
             'cabezas', coalesce(l.cabezas, 0),
             'pendiente', p.pendiente,
             'kg_neto', l.kg_neto, 'kg_bruto', l.kg_bruto,
             'dte_entrada', l.dte_entrada,
             'destino', l.destino)
           order by l.orden_venta nulls last, l.created_at)
      from public.egreso_pendiente_lotes(p_remate) p
      join public.remate_lotes l on l.id = p.lote_id
     where p.vivo), '[]'::jsonb));
end $$;
revoke all on function public.stock_evento_lotes(text,text) from public;
grant execute on function public.stock_evento_lotes(text,text) to anon, authenticated;
