
alter table public.player_hero_progress
 drop constraint if exists player_hero_progress_hero_level_check,
 drop constraint if exists player_hero_progress_star_level_check;
alter table public.player_hero_progress
 add constraint player_hero_progress_hero_level_check check (hero_level between 1 and 100),
 add constraint player_hero_progress_star_level_check check (star_level between 1 and 20);
