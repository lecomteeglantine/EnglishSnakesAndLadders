-- Teacher Studio V2 (V8). Safe to rerun: preserves accounts, games and rooms.
begin;
create table if not exists public.sl_teachers (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.sl_teachers enable row level security;
revoke all on public.sl_teachers from public, anon, authenticated;
create or replace function public.sl_is_teacher() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.sl_teachers where user_id=auth.uid())
$$;
revoke all on function public.sl_is_teacher() from public, anon, authenticated;
grant execute on function public.sl_is_teacher() to authenticated;
create table if not exists public.sl_games (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 title text not null check (char_length(btrim(title)) between 1 and 120),
 level text not null default 'Mixed levels' check (level in ('A1–A2','A2–B1','B1–B2','B2–C1','Mixed levels')),
 questions jsonb not null check (jsonb_typeof(questions)='array' and jsonb_array_length(questions) between 1 and 300 and octet_length(questions::text)<=350000),
 published boolean not null default false,
 updated_at timestamptz not null default now()
);
alter table public.sl_games add column if not exists settings jsonb not null default '{}'::jsonb;
alter table public.sl_games enable row level security;
revoke all on public.sl_games from public, anon, authenticated;
grant select,insert,update,delete on public.sl_games to authenticated;
drop policy if exists sl_teacher_own on public.sl_games;
create policy sl_teacher_own on public.sl_games for all to authenticated
 using (owner_id=auth.uid() and public.sl_is_teacher())
 with check (owner_id=auth.uid() and public.sl_is_teacher());
create or replace function public.sl_public_game(p_id uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',id,'title',title,'level',level,'questions',questions,'settings',settings)
 from public.sl_games where id=p_id and published
$$;
revoke all on function public.sl_public_game(uuid) from public, anon, authenticated;
grant execute on function public.sl_public_game(uuid) to anon,authenticated;
-- To authorize an existing teacher account, run separately with their actual UUID:
-- insert into public.sl_teachers(user_id) values ('UUID-HERE') on conflict do nothing;

create table if not exists public.sl_rooms (
 code text primary key, tokens uuid[] not null, state jsonb not null,
 updated_at timestamptz not null default now()
);
alter table public.sl_rooms enable row level security;
revoke all on public.sl_rooms from public, anon, authenticated;
create or replace function public.sl_room(p_action text, p_code text default '', p_token uuid default null, p_name text default 'Player', p_version integer default -1)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.sl_rooms%rowtype; s jsonb; seat integer; code_new text; n integer; t integer; f integer; d integer; l integer; dest integer; v integer; nm text; phase text; av integer; requested integer; game jsonb; qcount integer; qi integer; used jsonb; total integer; seconds integer; q jsonb; choice integer; is_correct boolean; deadline bigint; penalty boolean; expired boolean;
begin
 if p_token is null then raise exception 'Missing player token'; end if;
 if p_name ~ '^@[0-9]{1,2}[|]' then
  requested:=substring(p_name from '^@([0-9]{1,2})[|]')::integer;
  if requested not between 0 and 23 then raise exception 'Choose a valid avatar'; end if;
  nm:=left(coalesce(nullif(btrim(regexp_replace(p_name,'^@[0-9]{1,2}[|]','')),''),'Player'),24);
 else
  nm:=left(coalesce(nullif(btrim(p_name),''),'Player'),24);
 end if;
 if p_action='create' then
  av:=coalesce(requested,0);
  if nullif(btrim(p_code),'') is not null then
   if p_code !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid game link'; end if;
   game:=public.sl_public_game(p_code::uuid);
   if game is null then raise exception 'This game is not published or does not exist'; end if;
  end if;
  loop
   code_new:=upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
   s:=jsonb_build_object('phase','lobby','turn',0,'version',0,'players',jsonb_build_array(jsonb_build_object('name',nm,'pos',0,'avatar',av)),'event',null);
   if game is not null then s:=s||jsonb_build_object('game',game,'used','[]'::jsonb); end if;
   insert into public.sl_rooms(code,tokens,state) values(code_new,array[p_token],s) on conflict do nothing;
   if found then exit; end if;
  end loop;
  return jsonb_build_object('code',code_new,'seat',0,'state',s);
 end if;
 select * into r from public.sl_rooms where code=upper(btrim(p_code)) and updated_at>now()-interval '24 hours' for update;
 if not found then raise exception 'Room not found or expired'; end if;
 s:=r.state;
 total:=case s#>>'{game,settings,board}' when '25' then 25 when '49' then 49 when '100' then 100 else 36 end;
 seconds:=case s#>>'{game,settings,seconds}' when '30' then 30 when '60' then 60 when '90' then 90 else 0 end;
 penalty:=coalesce(s#>>'{game,settings,penalty}','false')='true';
 phase:=s->>'phase'; t:=(s->>'turn')::integer; v:=(s->>'version')::integer; n:=jsonb_array_length(s->'players');
 seat:=array_position(r.tokens,p_token)-1;
 if p_action='join' then
  if seat is not null then return jsonb_build_object('code',r.code,'seat',seat,'state',s); end if;
  if phase<>'lobby' or n>=4 then raise exception 'Room is full or game already started'; end if;
  if requested is null then
   select candidate into av from generate_series(0,23) as a(candidate)
    where not exists (select 1 from jsonb_array_elements(s->'players') with ordinality as pl(value,ord) where coalesce((pl.value->>'avatar')::integer,(pl.ord-1)::integer)=candidate)
    order by candidate limit 1;
  else
   av:=requested;
   if exists (select 1 from jsonb_array_elements(s->'players') with ordinality as pl(value,ord) where coalesce((pl.value->>'avatar')::integer,(pl.ord-1)::integer)=av) then
    raise exception 'This avatar is already taken. Please choose another one.';
   end if;
  end if;
  seat:=n; r.tokens:=array_append(r.tokens,p_token);
  s:=jsonb_set(s,'{players}',(s->'players')||jsonb_build_array(jsonb_build_object('name',nm,'pos',0,'avatar',av)));
 elsif seat is null then raise exception 'Not a member of this room';
 elsif p_action='state' then return jsonb_build_object('code',r.code,'seat',seat,'state',s);
 else
  if p_version<>v then raise exception 'Game updated — try again'; end if;
  if p_action='start' and phase='lobby' and seat=0 and n>=2 then s:=jsonb_set(s,'{phase}','"roll"');
  elsif p_action='roll' and phase='roll' and seat=t then
   f:=(s#>>array['players',t::text,'pos'])::integer; d:=1+floor(random()*6)::integer; l:=least(total,f+d);
   dest:=case total
    when 25 then case l when 3 then 13 when 7 then 18 when 14 then 23 when 24 then 16 when 20 then 9 when 12 then 5 else l end
    when 49 then case l when 3 then 17 when 10 then 26 when 28 then 43 when 47 then 34 when 35 then 16 when 23 then 6 else l end
    when 100 then case l when 4 then 24 when 13 then 45 when 32 then 59 when 58 then 81 when 73 then 92 when 96 then 76 when 88 then 54 when 67 then 36 when 49 then 19 when 29 then 9 else l end
    else case l when 3 then 15 when 8 then 20 when 19 then 30 when 34 then 24 when 27 then 10 when 17 then 5 else l end end;
   s:=jsonb_set(s,array['players',t::text,'pos'],to_jsonb(dest));
   qcount:=coalesce(jsonb_array_length(s#>'{game,questions}'),12);
   used:=coalesce(s->'used','[]'::jsonb);
   if jsonb_array_length(used)>=qcount then used:='[]'::jsonb; end if;
   select candidate into qi from generate_series(0,qcount-1) as g(candidate)
     where not (used @> jsonb_build_array(candidate)) order by random() limit 1;
   s:=jsonb_set(s,'{used}',used||jsonb_build_array(qi));
   s:=jsonb_set(s,'{event}',jsonb_build_object('id',v+1,'player',t,'die',d,'from',f,'landed',l,'to',dest,'question',qi));
   if seconds>0 then
    deadline:=floor(extract(epoch from clock_timestamp())*1000)::bigint+(seconds+4)*1000;
    s:=jsonb_set(s,'{event,deadline}',to_jsonb(deadline));
   end if;
   s:=jsonb_set(s,'{phase}','"answer"');
  elsif p_action='grade' and phase='answer' and seat=t then
   q:=s#>array['game','questions',s#>>'{event,question}'];
   if coalesce(q->>'type','open')<>'mcq' or s#>'{event,graded}' is not null then raise exception 'Question cannot be graded'; end if;
   if p_name not in ('0','1','2','3') then raise exception 'Select an answer'; end if;
   deadline:=coalesce((s#>>'{event,deadline}')::bigint,0);
   if deadline>0 and floor(extract(epoch from clock_timestamp())*1000)>deadline then raise exception 'Time is up — next turn'; end if;
   choice:=p_name::integer;
   is_correct:=coalesce(q->>'correct','')=choice::text;
   s:=jsonb_set(s,'{event,graded}',jsonb_build_object('choice',choice,'correct',is_correct));
   if penalty and not is_correct then
    s:=jsonb_set(s,array['players',t::text,'pos'],s#>'{event,from}');
   end if;
  elsif p_action='next' and phase='answer' and seat=t then
   q:=s#>array['game','questions',s#>>'{event,question}'];
   deadline:=coalesce((s#>>'{event,deadline}')::bigint,0);
   expired:=deadline>0 and floor(extract(epoch from clock_timestamp())*1000)>deadline;
   if coalesce(q->>'type','open')='mcq' and s#>'{event,graded}' is null then
    if not expired then raise exception 'Choose an answer first'; end if;
    s:=jsonb_set(s,'{event,graded}',jsonb_build_object('choice',-1,'correct',false));
    if penalty then s:=jsonb_set(s,array['players',t::text,'pos'],s#>'{event,from}'); end if;
   end if;
   if (s#>>array['players',t::text,'pos'])::integer=total then s:=jsonb_set(s,'{phase}','"won"');
   else s:=jsonb_set(jsonb_set(s,'{turn}',to_jsonb((t+1)%n)),'{phase}','"roll"'); end if;
  else raise exception 'Action not allowed'; end if;
 end if;
 s:=jsonb_set(s,'{version}',to_jsonb(v+1));
 update public.sl_rooms set state=s,tokens=r.tokens,updated_at=now() where code=r.code;
 return jsonb_build_object('code',r.code,'seat',seat,'state',s);
end; $$;
revoke execute on function public.sl_room(text,text,uuid,text,integer) from public, anon, authenticated;
grant execute on function public.sl_room(text,text,uuid,text,integer) to anon;

commit;
