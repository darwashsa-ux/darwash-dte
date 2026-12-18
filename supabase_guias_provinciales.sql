-- Guías provinciales (Bs As: Casares, Villegas) del stock del evento.
-- APLICADO en prod 18/12/2026 con OK de Leo.
-- Una fila por remisión/guía leída de los PDF "Ingreso a Feria" del municipio.
-- Se accede sólo por RPC con el token de stock_evento (stock_evento_token).

create table if not exists public.guias_provinciales (
  id bigserial primary key,
  remate text not null,
  tipo text not null check (tipo in ('Remision','Guia')),
  nro text not null,
  ingreso text,
  productor text,
  cuit text not null,
  cats jsonb not null default '{}'::jsonb,
  archivo text,
  usuario text,
  created_at timestamptz not null default now(),
  unique (remate, tipo, nro)
);
alter table public.guias_provinciales enable row level security;
revoke all on public.guias_provinciales from anon, authenticated;
-- regla remates-app: tabla nueva en public con pista_bloqueo
drop policy if exists pista_bloqueo on public.guias_provinciales;
create policy pista_bloqueo on public.guias_provinciales as restrictive for all to authenticated
  using (coalesce((select public.mi_rol()),'') <> 'pista')
  with check (coalesce((select public.mi_rol()),'') <> 'pista');

create or replace function public.guias_prov_leer(p_token text, p_remate text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  return jsonb_build_object('ok', true, 'docs', coalesce((
    select jsonb_agg(jsonb_build_object('tipo', g.tipo, 'nro', g.nro, 'ingreso', g.ingreso, 'nombre', g.productor,
             'cuit', g.cuit, 'cats', g.cats, 'archivo', g.archivo, 'usuario', g.usuario, 'cargado', g.created_at)
             order by g.ingreso, g.id)
      from public.guias_provinciales g where g.remate = p_remate), '[]'::jsonb));
end $$;

-- p_docs: [{tipo, nro, ingreso, nombre, cuit, cats:{Vaca:n,...}, archivo}]; no pisa las ya cargadas.
create or replace function public.guias_prov_guardar(p_token text, p_remate text, p_docs jsonb, p_usuario text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens; v_n int;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  if p_remate is null or jsonb_typeof(p_docs) <> 'array' or jsonb_array_length(p_docs) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'datos_invalidos'); end if;
  insert into public.guias_provinciales (remate, tipo, nro, ingreso, productor, cuit, cats, archivo, usuario)
  select p_remate, d->>'tipo', d->>'nro', nullif(d->>'ingreso',''), left(d->>'nombre',200), d->>'cuit',
         coalesce(d->'cats','{}'::jsonb), left(d->>'archivo',200), left(p_usuario,80)
    from jsonb_array_elements(p_docs) d
   where d->>'tipo' in ('Remision','Guia') and coalesce(d->>'nro','') ~ '^\d+$'
     and coalesce(d->>'cuit','') <> '' and jsonb_typeof(d->'cats') = 'object'
  on conflict (remate, tipo, nro) do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'nuevos', v_n);
end $$;

-- p_ingreso null = borra todas las del remate; si no, sólo las de ese ingreso a feria.
create or replace function public.guias_prov_borrar(p_token text, p_remate text, p_ingreso text)
returns jsonb language plpgsql volatile security definer set search_path to 'public' as $$
declare v_tok public.remito_tokens; v_n int;
begin
  v_tok := public.stock_evento_token(p_token);
  if v_tok.id is null then return jsonb_build_object('ok', false, 'error', 'token_invalido'); end if;
  if v_tok.remate is not null and v_tok.remate is distinct from p_remate then
    return jsonb_build_object('ok', false, 'error', 'token_otro_remate'); end if;
  delete from public.guias_provinciales
   where remate = p_remate and (p_ingreso is null or ingreso is not distinct from p_ingreso);
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'borrados', v_n);
end $$;

revoke all on function public.guias_prov_leer(text,text) from public;
revoke all on function public.guias_prov_guardar(text,text,jsonb,text) from public;
revoke all on function public.guias_prov_borrar(text,text,text) from public;
grant execute on function public.guias_prov_leer(text,text) to anon, authenticated;
grant execute on function public.guias_prov_guardar(text,text,jsonb,text) to anon, authenticated;
grant execute on function public.guias_prov_borrar(text,text,text) to anon, authenticated;
