-- Cover foreign-key lookups used when reserving and resolving world targets.
create index if not exists world_locations_occupied_by_idx on public.world_locations(occupied_by) where occupied_by is not null;
create index if not exists world_marches_target_player_idx on public.world_marches(target_player_id) where target_player_id is not null;
