-- Glyph history only. No provider URLs, credentials, local paths or raw IDs.
create table if not exists public.glyph_heads (
 user_id uuid primary key references auth.users(id) on delete cascade,
 revision bigint not null default 0
);
create table if not exists public.glyph_history (
 user_id uuid not null references auth.users(id) on delete cascade,
 content_key text not null, descriptor jsonb not null, state jsonb not null,
 revision bigint not null, redirect_to text,
 primary key(user_id,content_key)
);
create index if not exists glyph_history_revision on public.glyph_history(user_id,revision);
create table if not exists public.glyph_aliases (
 user_id uuid not null references auth.users(id) on delete cascade,
 fingerprint text not null, content_key text not null, descriptor jsonb not null,
 primary key(user_id,fingerprint)
);
create table if not exists public.glyph_events (
 user_id uuid not null references auth.users(id) on delete cascade,
 event_id uuid not null, response jsonb not null, primary key(user_id,event_id)
);
alter table public.glyph_heads enable row level security;
alter table public.glyph_history enable row level security;
alter table public.glyph_aliases enable row level security;
alter table public.glyph_events enable row level security;
revoke all on public.glyph_heads,public.glyph_history,public.glyph_aliases,public.glyph_events from anon,authenticated;
drop policy if exists own_history on public.glyph_history;
create policy own_history on public.glyph_history using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
drop policy if exists own_aliases on public.glyph_aliases;
create policy own_aliases on public.glyph_aliases using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
drop policy if exists own_heads on public.glyph_heads;
create policy own_heads on public.glyph_heads using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
drop policy if exists own_events on public.glyph_events;
create policy own_events on public.glyph_events using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);

create or replace function public.glyph_validate(p_key text,p_descriptor jsonb,p_state jsonb)
returns void language plpgsql set search_path='' as $$
begin
 if length(p_key)>180 or p_key !~ '^(unmatched:[a-f0-9-]{36}|title:[a-f0-9]{64}|tmdb:(movie|series):[0-9]+(:s[0-9]+:e[0-9]+)?)$' then raise exception 'invalid content key';end if;
 if jsonb_typeof(p_descriptor)<>'object' or jsonb_typeof(p_state)<>'object' then raise exception 'invalid payload';end if;
 if exists(select 1 from jsonb_object_keys(p_descriptor) k where k not in ('kind','title','year','season','episode','tmdb_id'))
 or exists(select 1 from jsonb_object_keys(p_state) k where k not in ('position_ms','duration_ms','played_at','finished','hidden')) then raise exception 'unexpected fields';end if;
 if coalesce(p_descriptor->>'kind','') not in ('movie','series') or coalesce(length(p_descriptor->>'title'),0) not between 1 and 500 then raise exception 'invalid descriptor';end if;
 if jsonb_typeof(p_state->'position_ms') is distinct from 'number' or jsonb_typeof(p_state->'duration_ms') is distinct from 'number'
 or jsonb_typeof(p_state->'played_at') is distinct from 'number' or jsonb_typeof(p_state->'finished') is distinct from 'boolean'
 or jsonb_typeof(p_state->'hidden') is distinct from 'boolean' then raise exception 'invalid checkpoint';end if;
 if (p_state->>'position_ms')::bigint<0 or (p_state->>'duration_ms')::bigint<0 or (p_state->>'position_ms')::bigint>604800000 or (p_state->>'duration_ms')::bigint>604800000 then raise exception 'checkpoint out of range';end if;
end $$;
revoke all on function public.glyph_validate(text,jsonb,jsonb) from public,anon,authenticated;

create or replace function public.glyph_pull(p_after bigint default 0)
returns jsonb language sql stable security definer set search_path='' as $$
 select case when auth.uid() is null then null else jsonb_build_object(
  'items',coalesce((select jsonb_agg(to_jsonb(r)-'user_id' order by r.revision) from
    (select * from public.glyph_history where user_id=auth.uid() and revision>greatest(p_after,0) order by revision limit 200) r),'[]'::jsonb),
  'aliases',coalesce((select jsonb_agg(to_jsonb(a)-'user_id') from public.glyph_aliases a where a.user_id=auth.uid()),'[]'::jsonb),
  'head',coalesce((select revision from public.glyph_heads where user_id=auth.uid()),0)) end
$$;

drop function if exists public.glyph_push(uuid,text,bigint,jsonb,jsonb,text);
create or replace function public.glyph_push(p_event_id uuid,p_content_key text,p_expected_revision bigint,p_descriptor jsonb,p_state jsonb,p_fingerprint text,p_can_match boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();r public.glyph_history;answer jsonb;k text:=p_content_key;rev bigint;
begin
 if u is null then raise exception 'authentication required';end if;
 perform public.glyph_validate(k,p_descriptor,p_state);
 if p_fingerprint !~ '^title:[a-f0-9]{64}$' then raise exception 'invalid alias';end if;
 insert into public.glyph_heads(user_id) values(u) on conflict do nothing;
 perform 1 from public.glyph_heads where user_id=u for update;
 select response into answer from public.glyph_events where user_id=u and event_id=p_event_id;
 if found then return answer;end if;
 select content_key into k from public.glyph_aliases where user_id=u and fingerprint=p_fingerprint;
 k:=coalesce(k,p_content_key);
 select * into r from public.glyph_history where user_id=u and content_key=k;
 if r.redirect_to is not null then k:=r.redirect_to;select * into r from public.glyph_history where user_id=u and content_key=k;end if;
 if coalesce(r.revision,0)<>p_expected_revision then
  if r.content_key is null then raise exception 'checkpoint disappeared';end if;
  return jsonb_build_object('outcome','conflict','row',to_jsonb(r)-'user_id');
 end if;
 update public.glyph_heads set revision=revision+1 where user_id=u returning revision into rev;
 insert into public.glyph_history(user_id,content_key,descriptor,state,revision) values(u,k,p_descriptor,p_state,rev)
 on conflict(user_id,content_key) do update set state=excluded.state,revision=excluded.revision
 returning * into r;
 if p_can_match then
  insert into public.glyph_aliases values(u,p_fingerprint,k,p_descriptor) on conflict(user_id,fingerprint) do nothing;
 end if;
 answer:=jsonb_build_object('outcome','applied','row',to_jsonb(r)-'user_id');
 insert into public.glyph_events values(u,p_event_id,answer);
 return answer;
end $$;

drop function if exists public.glyph_link(text,text,jsonb,text);
create or replace function public.glyph_link(p_fingerprint text,p_target text,p_descriptor jsonb,p_expected text,p_source_key text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();old_key text;r public.glyph_history;source public.glyph_history;rev bigint;
 empty_state jsonb:='{"position_ms":0,"duration_ms":0,"played_at":0,"hidden":false,"finished":false}'::jsonb;
begin
 if u is null then raise exception 'authentication required';end if;
 perform public.glyph_validate(p_target,p_descriptor,empty_state);
 if p_fingerprint !~ '^title:[a-f0-9]{64}$' then raise exception 'invalid alias';end if;
 insert into public.glyph_heads(user_id) values(u) on conflict do nothing;
 perform 1 from public.glyph_heads where user_id=u for update;
 select content_key into old_key from public.glyph_aliases where user_id=u and fingerprint=p_fingerprint;
 old_key:=coalesce(old_key,p_fingerprint);
 if old_key<>p_expected then raise exception 'association changed; refresh and retry';end if;
 select * into source from public.glyph_history where user_id=u and content_key=old_key;
 if source.content_key is null and p_source_key like 'unmatched:%' then
  select * into source from public.glyph_history where user_id=u and content_key=p_source_key;
 end if;
 select * into r from public.glyph_history where user_id=u and content_key=p_target;
 if r.redirect_to is not null then raise exception 'target redirected; refresh';end if;
 update public.glyph_heads set revision=revision+1 where user_id=u returning revision into rev;
 if r.content_key is null then
  insert into public.glyph_history values(u,p_target,p_descriptor,coalesce(source.state,empty_state),rev,null) returning * into r;
 else
  update public.glyph_history set revision=rev where user_id=u and content_key=p_target returning * into r;
 end if;
 insert into public.glyph_aliases values(u,p_fingerprint,p_target,p_descriptor)
 on conflict(user_id,fingerprint) do update set content_key=excluded.content_key,descriptor=excluded.descriptor;
 -- Retire only the fallback created for this exact metadata alias. A corrected
 -- TMDB association must never retire another real movie/episode's history.
 if (source.content_key=p_fingerprint or source.content_key like 'unmatched:%') and source.content_key<>p_target then
  update public.glyph_heads set revision=revision+1 where user_id=u returning revision into rev;
  update public.glyph_history set redirect_to=p_target,revision=rev where user_id=u and content_key=source.content_key;
 end if;
 return to_jsonb(r)-'user_id';
end $$;
revoke all on function public.glyph_pull(bigint),public.glyph_push(uuid,text,bigint,jsonb,jsonb,text,boolean),public.glyph_link(text,text,jsonb,text,text) from public,anon;
grant execute on function public.glyph_pull(bigint),public.glyph_push(uuid,text,bigint,jsonb,jsonb,text,boolean),public.glyph_link(text,text,jsonb,text,text) to authenticated;
