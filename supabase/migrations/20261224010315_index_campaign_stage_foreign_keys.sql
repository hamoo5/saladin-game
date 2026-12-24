create index if not exists campaign_battle_sessions_stage_no_idx on private.campaign_battle_sessions(stage_no);
create index if not exists campaign_stage_results_stage_no_idx on private.campaign_stage_results(stage_no);
create index if not exists campaign_stage_results_user_id_idx on private.campaign_stage_results(user_id);