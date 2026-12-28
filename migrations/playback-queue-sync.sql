-- Account playback recovery and room-scoped read-only guest queue.
-- Additive: no modification of catalog, library, existing transport RPCs or statistics.
begin;
create table if not exists noise_share_private.playback_queues (
  user_id uuid primary key references auth.users(id) on delete cascade,
  device_id uuid not null, state jsonb not null,
  revision bigint not null default 1, updated_at timestamptz not null default clock_timestamp()
);
create table if not exists noise_share_private.room_queues (
  room_id uuid primary key references noise_share_private.rooms(id) on delete cascade,
  host_id uuid not null, device_id uuid not null, state jsonb not null,
  revision bigint not null default 1, updated_at timestamptz not null default clock_timestamp()
);
alter table noise_share_private.playback_queues enable row level security;
alter table noise_share_private.room_queues enable row level security;
revoke all on noise_share_private.playback_queues, noise_share_private.room_queues from public, anon, authenticated;

create or replace function noise_share_private.queue_sync(p_device uuid, p_room uuid, p_state jsonb, p_revision bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); host uuid; active_device uuid; current_revision bigint:=0; saved jsonb; writer uuid; stamp timestamptz; clean jsonb; idx int; pos double precision; mode text; conflict boolean:=false;
begin
  if me is null or p_device is null or not public.noise_social_member(me) then
    raise exception 'Cuenta no autorizada' using errcode='42501';
  end if;
  if p_room is not null then
    select r.host into host from noise_share_private.rooms r join noise_share_private.members m on m.room_id=r.id
    where r.id=p_room and r.expires_at>clock_timestamp() and m.user_id=me and m.status='joined';
    if host is null then raise exception 'Sala no disponible' using errcode='42501'; end if;
    if p_state is not null and host<>me then raise exception 'Solo el anfitrión puede escribir la cola' using errcode='42501'; end if;
    if p_state is not null then perform pg_advisory_xact_lock(hashtextextended('noise-queue-room:'||p_room::text,0)); end if;
    select q.state,q.revision,q.device_id,q.updated_at into saved,current_revision,writer,stamp
      from noise_share_private.room_queues q where q.room_id=p_room and q.host_id=host;
  else
    if p_state is not null then perform pg_advisory_xact_lock(hashtextextended('noise-device:'||me::text,0));end if;
    select device_id into active_device from noise_share_private.device_playback where user_id=me and expires_at>clock_timestamp()
      and updated_at+case when coalesce((state->>'playing')::boolean,false) then interval '90 seconds' when state->>'track' is not null then interval '20 seconds' else interval '30 seconds' end>clock_timestamp();
    select q.state,q.revision,q.device_id,q.updated_at into saved,current_revision,writer,stamp
      from noise_share_private.playback_queues q where q.user_id=me;
  end if;
  current_revision:=coalesce(current_revision,0);
  if p_state is not null then
    if (active_device is not null and active_device<>p_device) or p_revision is distinct from current_revision then conflict:=true;
    else
      if jsonb_typeof(p_state) is distinct from 'object' or octet_length(p_state::text)>250000
        or jsonb_typeof(p_state->'track_ids') is distinct from 'array'
        or jsonb_array_length(p_state->'track_ids') not between 1 and 5000
        or exists(select 1 from jsonb_array_elements(p_state->'track_ids') e(v) where jsonb_typeof(v)<>'string' or v#>>'{}' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        or jsonb_typeof(p_state->'index') is distinct from 'number'
        or jsonb_typeof(p_state->'position') is distinct from 'number'
        or jsonb_typeof(p_state->'shuffle') is distinct from 'boolean'
        or coalesce(p_state->>'repeat','') not in ('off','all','one') then raise exception 'Cola inválida'; end if;
      idx:=(p_state->>'index')::int; pos:=(p_state->>'position')::double precision;
      if idx<0 or idx>=jsonb_array_length(p_state->'track_ids') or pos not between 0 and 86400 then raise exception 'Posición inválida'; end if;
      clean:=jsonb_build_object('track_ids',p_state->'track_ids','index',idx,'position',pos,'shuffle',p_state->'shuffle','repeat',p_state->>'repeat');
      if jsonb_typeof(p_state->'origin_playlist')='string' and length(p_state->>'origin_playlist')<=128 then clean:=clean||jsonb_build_object('origin_playlist',p_state->'origin_playlist');end if;
      if jsonb_typeof(p_state->'origin_album')='string' and length(p_state->>'origin_album')<=300 then clean:=clean||jsonb_build_object('origin_album',p_state->'origin_album');end if;
      if clean is distinct from saved or writer is distinct from p_device then
        current_revision:=current_revision+1;stamp:=clock_timestamp();saved:=clean;writer:=p_device;
        if p_room is null then
          insert into noise_share_private.playback_queues(user_id,device_id,state,revision,updated_at) values(me,p_device,clean,current_revision,stamp)
          on conflict(user_id) do update set device_id=excluded.device_id,state=excluded.state,revision=excluded.revision,updated_at=excluded.updated_at;
        else
          insert into noise_share_private.room_queues(room_id,host_id,device_id,state,revision,updated_at) values(p_room,host,p_device,clean,current_revision,stamp)
          on conflict(room_id) do update set host_id=excluded.host_id,device_id=excluded.device_id,state=excluded.state,revision=excluded.revision,updated_at=excluded.updated_at;
        end if;
      end if;
    end if;
  end if;
  return jsonb_build_object('revision',current_revision,'state',saved,'writer',writer,'active_device',active_device,'updated_ms',coalesce(extract(epoch from stamp)*1000,0),'conflict',conflict);
end;
$$;
revoke all on function noise_share_private.queue_sync(uuid,uuid,jsonb,bigint) from public, anon;
grant execute on function noise_share_private.queue_sync(uuid,uuid,jsonb,bigint) to authenticated;
create or replace function public.noise_queue_sync(p_device uuid,p_room uuid default null,p_state jsonb default null,p_revision bigint default null)
returns jsonb language sql security invoker set search_path='' as $$
select noise_share_private.queue_sync(p_device,p_room,p_state,p_revision)
$$;
revoke all on function public.noise_queue_sync(uuid,uuid,jsonb,bigint) from public, anon;
grant execute on function public.noise_queue_sync(uuid,uuid,jsonb,bigint) to authenticated;
commit;
