-- Daily Spin: authenticated, atomic 30-day circuit progression and rewards.
-- The migration resets only old Treasure Map feature data; unrelated history stays intact.

CREATE TABLE public.daily_spin_circuits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  cycle_number integer NOT NULL CHECK (cycle_number > 0),
  current_position integer NOT NULL DEFAULT 0 CHECK (current_position BETWEEN 0 AND 30),
  started_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, cycle_number)
);
CREATE UNIQUE INDEX daily_spin_one_open_circuit_per_user ON public.daily_spin_circuits(user_id) WHERE completed_at IS NULL;
CREATE INDEX daily_spin_circuits_recent ON public.daily_spin_circuits(user_id, completed_at DESC);

CREATE TABLE public.daily_spin_challenges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  circuit_id uuid NOT NULL REFERENCES public.daily_spin_circuits(id) ON DELETE CASCADE,
  challenge_date date NOT NULL, title text NOT NULL, description text NOT NULL, phase_theme text,
  is_completed boolean NOT NULL DEFAULT false, completed_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(user_id, challenge_date), UNIQUE(id,user_id)
);
CREATE INDEX daily_spin_challenges_history ON public.daily_spin_challenges(user_id,challenge_date DESC);

CREATE TABLE public.daily_spin_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  circuit_id uuid NOT NULL REFERENCES public.daily_spin_circuits(id) ON DELETE CASCADE,
  milestone integer NOT NULL CHECK(milestone IN(10,20,30)), color text NOT NULL CHECK(color IN('green','blue','gold')),
  status text NOT NULL DEFAULT 'available' CHECK(status IN('available','redeemed')), reward_snapshot jsonb,
  selection_weight integer CHECK(selection_weight>0), application_status text NOT NULL DEFAULT 'pending' CHECK(application_status IN('pending','applied')),
  issued_at timestamptz NOT NULL DEFAULT now(), redeemed_at timestamptz, UNIQUE(circuit_id,milestone),
  CHECK((status='available' AND redeemed_at IS NULL AND reward_snapshot IS NULL AND selection_weight IS NULL AND application_status='pending') OR
        (status='redeemed' AND redeemed_at IS NOT NULL AND reward_snapshot IS NOT NULL AND selection_weight IS NOT NULL AND application_status='applied'))
);
CREATE INDEX daily_spin_tickets_user_history ON public.daily_spin_tickets(user_id,issued_at DESC);

CREATE TABLE public.daily_spin_reward_config (
  ticket_color text NOT NULL CHECK(ticket_color IN('green','blue','gold')), reward_key text NOT NULL,
  reward_value jsonb NOT NULL, selection_weight integer NOT NULL CHECK(selection_weight>0), enabled boolean NOT NULL DEFAULT true,
  PRIMARY KEY(ticket_color,reward_key)
);
ALTER TABLE public.daily_spin_reward_config ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.daily_spin_reward_config FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.daily_spin_reward_config TO service_role;
INSERT INTO public.daily_spin_reward_config(ticket_color,reward_key,reward_value,selection_weight) VALUES
('green','xp_20','{"type":"xp","amount":20,"label":"20 XP"}',4),
('green','xp_30','{"type":"xp","amount":30,"label":"30 XP"}',2),
('green','xp_10','{"type":"xp","amount":10,"label":"10 XP"}',2),
('green','xp_5','{"type":"xp","amount":5,"label":"5 XP"}',2),
('blue','xp_50','{"type":"xp","amount":50,"label":"50 XP"}',5),
('blue','xp_70','{"type":"xp","amount":70,"label":"70 XP"}',3),
('blue','xp_100','{"type":"xp","amount":100,"label":"100 XP"}',2),
('gold','characters_5000','{"type":"characters","amount":5000,"label":"5,000 free mentor-message characters"}',2),
('gold','toll_free_5_days','{"type":"toll_free","days":5,"label":"5 days toll-free"}',1),
('gold','xp_multiplier_5','{"type":"xp_multiplier","multiplier":5,"hours":24,"label":"5× XP for 24 hours"}',1);

CREATE TABLE public.daily_spin_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
 circuit_id uuid NOT NULL REFERENCES public.daily_spin_circuits(id) ON DELETE CASCADE,
 challenge_id uuid REFERENCES public.daily_spin_challenges(id) ON DELETE SET NULL,
 ticket_id uuid REFERENCES public.daily_spin_tickets(id) ON DELETE SET NULL,
 event_type text NOT NULL CHECK(event_type IN('challenge_completed','ticket_issued','ticket_redeemed')),
 event_data jsonb NOT NULL DEFAULT '{}'::jsonb, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX daily_spin_one_completion_event ON public.daily_spin_events(challenge_id) WHERE event_type='challenge_completed';
CREATE UNIQUE INDEX daily_spin_one_redemption_event ON public.daily_spin_events(ticket_id) WHERE event_type='ticket_redeemed';
CREATE INDEX daily_spin_events_history ON public.daily_spin_events(user_id,created_at DESC);

CREATE TABLE public.daily_spin_character_credits (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
 circuit_id uuid NOT NULL REFERENCES public.daily_spin_circuits(id) ON DELETE CASCADE,
 ticket_id uuid NOT NULL UNIQUE REFERENCES public.daily_spin_tickets(id) ON DELETE CASCADE,
 granted_characters integer NOT NULL CHECK(granted_characters=5000),
 remaining_characters integer NOT NULL CHECK(remaining_characters BETWEEN 0 AND granted_characters), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX daily_spin_character_credits_available ON public.daily_spin_character_credits(user_id,created_at) WHERE remaining_characters>0;
CREATE TABLE public.daily_spin_toll_free_entitlements (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
 circuit_id uuid NOT NULL REFERENCES public.daily_spin_circuits(id) ON DELETE CASCADE,
 ticket_id uuid NOT NULL UNIQUE REFERENCES public.daily_spin_tickets(id) ON DELETE CASCADE,
 starts_at timestamptz NOT NULL, expires_at timestamptz NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), CHECK(expires_at>starts_at)
);
CREATE INDEX daily_spin_toll_free_active ON public.daily_spin_toll_free_entitlements(user_id,expires_at DESC);
CREATE TABLE public.daily_spin_toll_free_uses (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
 entitlement_id uuid NOT NULL REFERENCES public.daily_spin_toll_free_entitlements(id) ON DELETE CASCADE,
 request_id uuid NOT NULL, feature text NOT NULL, used_at timestamptz NOT NULL DEFAULT now(), UNIQUE(user_id,request_id,feature)
);
CREATE TABLE public.daily_spin_message_usage (
 user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE, request_id uuid NOT NULL,
 output_characters integer NOT NULL CHECK(output_characters>=0), covered_characters integer NOT NULL CHECK(covered_characters>=0),
 xp_charged integer NOT NULL CHECK(xp_charged>=0), created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(user_id,request_id)
);
CREATE TABLE public.daily_spin_image_authorizations (
 user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE, request_id uuid NOT NULL,
 billing_mode text NOT NULL CHECK(billing_mode IN('included','toll_free','xp')),
 reserved_amount integer NOT NULL DEFAULT 0 CHECK(reserved_amount>=0), created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(user_id,request_id)
);

DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['daily_spin_circuits','daily_spin_challenges','daily_spin_tickets','daily_spin_events','daily_spin_character_credits','daily_spin_toll_free_entitlements','daily_spin_toll_free_uses','daily_spin_message_usage','daily_spin_image_authorizations'] LOOP
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (auth.uid()=user_id)',t||'_read_own',t);
 END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.daily_spin_state(p_user_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,extensions AS $$
DECLARE c public.daily_spin_circuits%ROWTYPE; d public.daily_spin_challenges%ROWTYPE; today date := (now() AT TIME ZONE 'UTC')::date;
BEGIN
 SELECT * INTO c FROM public.daily_spin_circuits WHERE user_id=p_user_id AND completed_at IS NULL ORDER BY cycle_number DESC LIMIT 1;
 IF NOT FOUND THEN INSERT INTO public.daily_spin_circuits(user_id,cycle_number) SELECT p_user_id,coalesce(max(cycle_number),0)+1 FROM public.daily_spin_circuits WHERE user_id=p_user_id RETURNING * INTO c; END IF;
 IF c.current_position<30 THEN
  SELECT * INTO d FROM public.daily_spin_challenges WHERE user_id=p_user_id AND challenge_date=today;
  IF NOT FOUND THEN
   INSERT INTO public.daily_spin_challenges(user_id,circuit_id,challenge_date,title,description,phase_theme)
   SELECT p_user_id,c.id,today,x.title,'Spend 15–30 focused minutes on '||lower(x.title)||' for '||coalesce(p.title,'your current goal')||'. Finish one concrete, visible piece of progress.',p.title
   FROM (SELECT 1) seed
   CROSS JOIN LATERAL (SELECT candidate title FROM unnest(ARRAY['Quick momentum check','One-step win','Micro progress sprint','Proof-of-work task','Bridge task','Alignment check','Focused follow-through']) o(candidate)
    WHERE candidate<>coalesce((SELECT title FROM public.daily_spin_challenges WHERE user_id=p_user_id ORDER BY challenge_date DESC LIMIT 1),'') ORDER BY random() LIMIT 1) x
   LEFT JOIN LATERAL (SELECT rp.title FROM public.roadmaps r JOIN public.roadmap_phases rp ON rp.roadmap_id=r.id WHERE r.user_id=p_user_id AND r.status='active' ORDER BY rp.phase_order LIMIT 1) p ON true
   ON CONFLICT(user_id,challenge_date) DO NOTHING;
   SELECT * INTO d FROM public.daily_spin_challenges WHERE user_id=p_user_id AND challenge_date=today;
  END IF;
 ELSE SELECT * INTO d FROM public.daily_spin_challenges WHERE user_id=p_user_id AND challenge_date=today; END IF;
 IF d.id IS NOT NULL AND d.circuit_id<>c.id THEN d:=NULL; END IF;
 RETURN jsonb_build_object('circuit',to_jsonb(c),'challenge',CASE WHEN d.id IS NULL THEN NULL ELSE to_jsonb(d) END,
  'tickets',coalesce((SELECT jsonb_agg(to_jsonb(t)||jsonb_build_object('cycle_number',cc.cycle_number) ORDER BY (t.circuit_id=c.id) DESC,t.milestone) FROM public.daily_spin_tickets t JOIN public.daily_spin_circuits cc ON cc.id=t.circuit_id WHERE t.user_id=p_user_id AND (t.circuit_id=c.id OR (t.status='available' AND cc.cycle_number>=greatest(1,c.cycle_number-30))),'[]'::jsonb),
  'characterCreditsRemaining',coalesce((SELECT sum(remaining_characters)::integer FROM public.daily_spin_character_credits WHERE user_id=p_user_id),0),
  'tollFreeExpiresAt',(SELECT max(expires_at) FROM public.daily_spin_toll_free_entitlements WHERE user_id=p_user_id AND starts_at<=now() AND expires_at>now()),
  'activeMultiplier',(SELECT CASE WHEN xp_multiplier_expires_at>now() AND coalesce(active_xp_multiplier,1)>1 THEN jsonb_build_object('multiplier',active_xp_multiplier,'expires_at',xp_multiplier_expires_at) ELSE NULL END FROM public.user_xp WHERE user_id=p_user_id),
  'history',coalesce((SELECT jsonb_agg(jsonb_build_object('cycle_number',q.cycle_number,'completed_at',q.completed_at,'tickets',(SELECT coalesce(jsonb_agg(jsonb_build_object('color',t.color,'milestone',t.milestone,'reward_snapshot',t.reward_snapshot) ORDER BY t.milestone),'[]'::jsonb) FROM public.daily_spin_tickets t WHERE t.circuit_id=q.id) ORDER BY q.completed_at DESC) FROM (SELECT id,cycle_number,completed_at FROM public.daily_spin_circuits WHERE user_id=p_user_id AND completed_at IS NOT NULL ORDER BY completed_at DESC LIMIT 30) q),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_get_state() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,extensions AS $$ DECLARE u uuid:=auth.uid(); BEGIN IF u IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF; PERFORM 1 FROM public.users WHERE id=u FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'User not found'; END IF; RETURN public.daily_spin_state(u); END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_complete_challenge(p_challenge_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,extensions AS $$
DECLARE u uuid:=auth.uid(); d public.daily_spin_challenges%ROWTYPE; c public.daily_spin_circuits%ROWTYPE; n integer; col text;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF; PERFORM 1 FROM public.users WHERE id=u FOR UPDATE;
 SELECT * INTO d FROM public.daily_spin_challenges WHERE id=p_challenge_id AND user_id=u AND challenge_date=(now() AT TIME ZONE 'UTC')::date FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found or no longer active'; END IF;
 IF d.is_completed THEN RETURN jsonb_build_object('idempotent',true,'state',public.daily_spin_state(u)); END IF;
 SELECT * INTO c FROM public.daily_spin_circuits WHERE id=d.circuit_id AND user_id=u AND completed_at IS NULL FOR UPDATE;
 IF NOT FOUND OR c.current_position>=30 THEN RAISE EXCEPTION 'Circuit is not accepting progress'; END IF;
 UPDATE public.daily_spin_challenges SET is_completed=true,completed_at=now() WHERE id=d.id; n:=c.current_position+1;
 UPDATE public.daily_spin_circuits SET current_position=n WHERE id=c.id;
 INSERT INTO public.daily_spin_events(user_id,circuit_id,challenge_id,event_type,event_data) VALUES(u,c.id,d.id,'challenge_completed',jsonb_build_object('position',n,'challenge_date',d.challenge_date));
 IF n IN(10,20,30) THEN col:=CASE n WHEN 10 THEN 'green' WHEN 20 THEN 'blue' ELSE 'gold' END;
  INSERT INTO public.daily_spin_tickets(user_id,circuit_id,milestone,color) VALUES(u,c.id,n,col) ON CONFLICT(circuit_id,milestone) DO NOTHING;
  INSERT INTO public.daily_spin_events(user_id,circuit_id,event_type,event_data) VALUES(u,c.id,'ticket_issued',jsonb_build_object('milestone',n,'color',col)); END IF;
 RETURN jsonb_build_object('idempotent',false,'moved',1,'state',public.daily_spin_state(u));
END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_redeem_ticket(p_ticket_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,extensions AS $$
DECLARE u uuid:=auth.uid(); t public.daily_spin_tickets%ROWTYPE; total integer; bytes bytea; sample bigint; roll integer; limitval bigint; reward jsonb; weight integer; st jsonb;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF; PERFORM 1 FROM public.users WHERE id=u FOR UPDATE;
 SELECT * INTO t FROM public.daily_spin_tickets WHERE id=p_ticket_id AND user_id=u FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Ticket not found'; END IF;
 IF t.status='redeemed' THEN RETURN jsonb_build_object('repeat',true,'ticket',to_jsonb(t),'reward',t.reward_snapshot,'state',public.daily_spin_state(u)); END IF;
 SELECT sum(selection_weight)::integer INTO total FROM public.daily_spin_reward_config WHERE ticket_color=t.color AND enabled; IF coalesce(total,0)<=0 THEN RAISE EXCEPTION 'No enabled rewards'; END IF;
 limitval:=(4294967296/total)*total; LOOP bytes:=gen_random_bytes(4); sample:=get_byte(bytes,0)::bigint*16777216+get_byte(bytes,1)::bigint*65536+get_byte(bytes,2)::bigint*256+get_byte(bytes,3)::bigint; EXIT WHEN sample<limitval; END LOOP;
 roll:=(sample%total)::integer;
 SELECT a.reward_value,a.selection_weight INTO reward,weight FROM (SELECT reward_value,selection_weight,sum(selection_weight) OVER(ORDER BY reward_key) cumulative FROM public.daily_spin_reward_config WHERE ticket_color=t.color AND enabled) a WHERE a.cumulative>roll ORDER BY a.cumulative LIMIT 1;
 IF reward->>'type'='xp' THEN PERFORM public.credit_xp(u,(reward->>'amount')::bigint,'earned','daily_spin',t.id,'daily-spin:'||t.id::text,'Daily Spin reward',reward);
 ELSIF reward->>'type'='characters' THEN INSERT INTO public.daily_spin_character_credits(user_id,circuit_id,ticket_id,granted_characters,remaining_characters) VALUES(u,t.circuit_id,t.id,5000,5000);
 ELSIF reward->>'type'='toll_free' THEN INSERT INTO public.daily_spin_toll_free_entitlements(user_id,circuit_id,ticket_id,starts_at,expires_at) VALUES(u,t.circuit_id,t.id,now(),now()+interval '5 days');
 ELSE UPDATE public.user_xp SET active_xp_multiplier=5,xp_multiplier_expires_at=now()+interval '24 hours',updated_at=now() WHERE user_id=u; END IF;
 UPDATE public.daily_spin_tickets SET status='redeemed',reward_snapshot=reward,selection_weight=weight,application_status='applied',redeemed_at=now() WHERE id=t.id RETURNING * INTO t;
 INSERT INTO public.daily_spin_events(user_id,circuit_id,ticket_id,event_type,event_data) VALUES(u,t.circuit_id,t.id,'ticket_redeemed',jsonb_build_object('color',t.color,'reward',reward));
 IF t.milestone=30 THEN UPDATE public.daily_spin_circuits SET completed_at=now() WHERE id=t.circuit_id; INSERT INTO public.daily_spin_circuits(user_id,cycle_number) SELECT u,coalesce(max(cycle_number),0)+1 FROM public.daily_spin_circuits WHERE user_id=u;
 DELETE FROM public.daily_spin_circuits WHERE user_id=u AND completed_at IS NOT NULL AND id IN(SELECT id FROM public.daily_spin_circuits WHERE user_id=u AND completed_at IS NOT NULL ORDER BY completed_at DESC,cycle_number DESC OFFSET 30); END IF;
 st:=public.daily_spin_state(u); RETURN jsonb_build_object('repeat',false,'ticket',to_jsonb(t),'reward',reward,'state',st);
END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_consume_toll_free(p_user_id uuid,p_request_id uuid,p_feature text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE e uuid; BEGIN IF p_feature NOT IN('mentor_message','voice_session_free','voice_session_paid','image_upload') THEN RETURN false; END IF;
 IF EXISTS(SELECT 1 FROM public.daily_spin_toll_free_uses WHERE user_id=p_user_id AND request_id=p_request_id AND feature=p_feature) THEN RETURN true; END IF;
 SELECT id INTO e FROM public.daily_spin_toll_free_entitlements WHERE user_id=p_user_id AND starts_at<=now() AND expires_at>now() ORDER BY expires_at DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND THEN RETURN false; END IF; INSERT INTO public.daily_spin_toll_free_uses(user_id,entitlement_id,request_id,feature) VALUES(p_user_id,e,p_request_id,p_feature) ON CONFLICT DO NOTHING; RETURN true; END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_authorize_image(p_user_id uuid,p_request_id uuid,p_daily_limit integer,p_monthly_limit integer,p_overage_cost integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,extensions AS $$
DECLARE a public.daily_spin_image_authorizations%ROWTYPE; q public.image_voice_quotas%ROWTYPE; mode text;
BEGIN
 SELECT * INTO a FROM public.daily_spin_image_authorizations WHERE user_id=p_user_id AND request_id=p_request_id; IF FOUND THEN RETURN jsonb_build_object('allowed',true,'included',a.billing_mode='included','tollFree',a.billing_mode='toll_free','reservedAmount',a.reserved_amount,'repeat',true); END IF;
 INSERT INTO public.image_voice_quotas(user_id) VALUES(p_user_id) ON CONFLICT(user_id) DO NOTHING; SELECT * INTO q FROM public.image_voice_quotas WHERE user_id=p_user_id FOR UPDATE;
 IF q.images_today_date<>(now() AT TIME ZONE 'UTC')::date THEN UPDATE public.image_voice_quotas SET images_used_today=0,images_today_date=(now() AT TIME ZONE 'UTC')::date WHERE user_id=p_user_id RETURNING * INTO q; END IF;
 IF coalesce(q.images_used_today,0)>=p_daily_limit THEN RETURN jsonb_build_object('allowed',false,'reason','daily_image_limit_reached'); END IF;
 IF coalesce(q.images_used_this_month,0)<p_monthly_limit THEN mode:='included'; ELSIF public.daily_spin_consume_toll_free(p_user_id,p_request_id,'image_upload') THEN mode:='toll_free'; ELSE mode:='xp'; PERFORM public.reserve_xp(p_user_id,p_overage_cost,'image_upload',p_request_id,'image-reservation:'||p_request_id::text,'Image upload preflight','{}'::jsonb); END IF;
 UPDATE public.image_voice_quotas SET images_used_today=coalesce(images_used_today,0)+1,images_used_this_month=CASE WHEN mode='included' THEN coalesce(images_used_this_month,0)+1 ELSE images_used_this_month END,updated_at=now() WHERE user_id=p_user_id;
 INSERT INTO public.daily_spin_image_authorizations(user_id,request_id,billing_mode,reserved_amount) VALUES(p_user_id,p_request_id,mode,CASE WHEN mode='xp' THEN p_overage_cost ELSE 0 END);
 RETURN jsonb_build_object('allowed',true,'included',mode='included','tollFree',mode='toll_free','reservedAmount',CASE WHEN mode='xp' THEN p_overage_cost ELSE 0 END,'repeat',false);
END $$;
CREATE OR REPLACE FUNCTION public.daily_spin_finalize_mentor_message(p_user_id uuid,p_request_id uuid,p_reserved_amount integer,p_total_tokens integer,p_output_tokens integer,p_output_characters integer,p_toll_free boolean DEFAULT false) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE x public.user_xp%ROWTYPE; old public.daily_spin_message_usage%ROWTYPE; chars integer:=greatest(0,p_output_characters); covered integer:=0; actual integer:=greatest(0,ceil(greatest(0,p_total_tokens)::numeric/2000)::integer); charge integer; take integer; remaining bigint; dr bigint:=0; dp bigint:=0; de bigint:=0;
BEGIN
 SELECT * INTO old FROM public.daily_spin_message_usage WHERE user_id=p_user_id AND request_id=p_request_id; IF FOUND THEN RETURN jsonb_build_object('success',true,'repeat',true,'coveredCharacters',old.covered_characters,'xpCharged',old.xp_charged); END IF;
 SELECT * INTO x FROM public.user_xp WHERE user_id=p_user_id FOR UPDATE; IF x.reserved_xp<p_reserved_amount THEN RAISE EXCEPTION 'Invalid XP reservation'; END IF;
 IF NOT p_toll_free THEN FOR old IN SELECT * FROM public.daily_spin_character_credits WHERE user_id=p_user_id AND remaining_characters>0 ORDER BY created_at,id FOR UPDATE LOOP EXIT WHEN chars<=0; take:=least(chars,old.remaining_characters); UPDATE public.daily_spin_character_credits SET remaining_characters=remaining_characters-take WHERE id=old.id; chars:=chars-take; covered:=covered+take; END LOOP; END IF;
 charge:=CASE WHEN p_output_characters>0 THEN actual-floor(actual::numeric*least(covered,p_output_characters)::numeric/p_output_characters)::integer ELSE actual END; IF p_toll_free THEN charge:=0; END IF;
 remaining:=charge; take:=least(x.rollover,remaining); dr:=-take; remaining:=remaining-take; take:=least(x.purchased,remaining); dp:=-take; remaining:=remaining-take; take:=least(x.earned,remaining); de:=-take; remaining:=remaining-take; IF remaining<>0 THEN RAISE EXCEPTION 'Insufficient XP'; END IF;
 UPDATE public.user_xp SET rollover=rollover+dr,purchased=purchased+dp,earned=earned+de,reserved_xp=reserved_xp-p_reserved_amount,updated_at=now() WHERE user_id=p_user_id RETURNING * INTO x;
 INSERT INTO public.xp_transactions(user_id,transaction_type,amount,delta_rollover,delta_purchased,delta_earned,delta_reserved,balance_rollover,balance_purchased,balance_earned,balance_reserved,reference_type,idempotency_key,description,metadata) VALUES(p_user_id,'deduct',charge,dr,dp,de,-p_reserved_amount,x.rollover,x.purchased,x.earned,x.reserved_xp,'mentor_message',p_request_id::text,'mentor message with Daily Spin credit',jsonb_build_object('output_characters',p_output_characters,'covered_characters',covered,'xp_charged',charge));
 INSERT INTO public.daily_spin_message_usage(user_id,request_id,output_characters,covered_characters,xp_charged) VALUES(p_user_id,p_request_id,greatest(0,p_output_characters),covered,charge);
 RETURN jsonb_build_object('success',true,'repeat',false,'coveredCharacters',covered,'xpCharged',charge);
END $$;
CREATE OR REPLACE FUNCTION public.award_grind_xp(p_user_id uuid,p_amount integer) RETURNS TABLE(awarded integer,new_monthly_earned integer,locked boolean) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE cap integer; earned_now integer; mult numeric:=1; requested integer; actual integer;
BEGIN SELECT monthly_earn_cap,monthly_earned,CASE WHEN xp_multiplier_expires_at>now() THEN coalesce(active_xp_multiplier,1) ELSE 1 END INTO cap,earned_now,mult FROM public.user_xp WHERE user_id=p_user_id FOR UPDATE;
 requested:=floor(greatest(0,p_amount)*greatest(1,mult))::integer; actual:=least(requested,greatest(0,cap-earned_now)); IF actual>0 THEN UPDATE public.user_xp SET earned=earned+actual,monthly_earned=monthly_earned+actual,grind_locked=(monthly_earned+actual>=monthly_earn_cap),updated_at=now() WHERE user_id=p_user_id; END IF;
 RETURN QUERY SELECT actual,earned_now+actual,(earned_now+actual>=cap); END $$;
REVOKE ALL ON FUNCTION public.daily_spin_state(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.daily_spin_get_state() FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.daily_spin_complete_challenge(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.daily_spin_redeem_ticket(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.daily_spin_consume_toll_free(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.daily_spin_authorize_image(uuid,uuid,integer,integer,integer) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.daily_spin_finalize_mentor_message(uuid,uuid,integer,integer,integer,integer,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daily_spin_get_state() TO authenticated;
GRANT EXECUTE ON FUNCTION public.daily_spin_complete_challenge(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.daily_spin_redeem_ticket(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.daily_spin_consume_toll_free(uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_spin_authorize_image(uuid,uuid,integer,integer,integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_spin_finalize_mentor_message(uuid,uuid,integer,integer,integer,integer,boolean) TO service_role;
REVOKE ALL ON FUNCTION public.reserve_xp(uuid,bigint,text,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.release_xp_reservation(uuid,bigint,text,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.deduct_xp(uuid,bigint,boolean,text,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.credit_xp(uuid,bigint,text,text,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.award_grind_xp(uuid,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_xp(uuid,bigint,text,uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.release_xp_reservation(uuid,bigint,text,uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.deduct_xp(uuid,bigint,boolean,text,uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.credit_xp(uuid,bigint,text,text,uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.award_grind_xp(uuid,integer) TO service_role;
DELETE FROM public.feature_credits WHERE source='treasure_map_reward';
DROP TABLE IF EXISTS public.treasure_map_reward_claims;
DROP TABLE IF EXISTS public.treasure_map_daily_tasks;
DROP TABLE IF EXISTS public.treasure_maps;
