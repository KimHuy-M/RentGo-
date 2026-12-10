BEGIN;
SET LOCAL search_path=rentgo,public;
DO $$
DECLARE u uuid; v uuid; b uuid; a timestamptz:=date_trunc('hour',now())+interval '48 hours'; z timestamptz:=a+interval '24 hours 30 minutes';
BEGIN
INSERT INTO account(phone,password_hash,display_name) VALUES('fixture','disabled','Test') RETURNING id INTO u;
INSERT INTO membership(person,role) VALUES(u,'customer');
INSERT INTO vehicle(owner_id,category,name,location,rate,listing) VALUES(u,'car','Fixture','Test',12,'published') RETURNING id INTO v;
INSERT INTO fee_policy(vehicle_id,percent,state,reviewer,reviewed_at) VALUES(v,10,'approved',u,now());
INSERT INTO hours SELECT v,d,k,time '00:00',time '24:00' FROM generate_series(1,7) d CROSS JOIN unnest(ARRAY['pickup','return']) k;
b:=reserve(u,v,a,z);
ASSERT (SELECT total=24 AND days=2 AND status='ST-01' AND fee_percent=10 FROM booking WHERE id=b);
UPDATE booking SET status='ST-02' WHERE id=b;
BEGIN PERFORM reserve(u,v,a,z); RAISE EXCEPTION 'Overlap accepted'; EXCEPTION WHEN exclusion_violation THEN NULL; END;
UPDATE booking SET status='ST-05' WHERE id=b;
b:=reserve(u,v,a,z);
PERFORM reserve(u,v,z,z+interval '24 hours');
UPDATE booking SET status='ST-03' WHERE id=b;
INSERT INTO ledger(booking_id,actor,kind,amount) VALUES(b,u,'received',14);
UPDATE booking SET status='ST-04' WHERE id=b;
ASSERT (SELECT net_due=10 FROM rental_balance WHERE id=b);
INSERT INTO ledger(booking_id,actor,kind,amount,reason) VALUES(b,u,'price_credit',2,'Agreed reduction');
ASSERT (SELECT net_due=8 FROM rental_balance WHERE id=b);
ASSERT (SELECT count(*)=3 FROM booking_event WHERE booking_id=b);
INSERT INTO review(booking_id,stars) VALUES(b,5);
BEGIN INSERT INTO review(booking_id,stars) VALUES(b,4); RAISE EXCEPTION 'Duplicate review'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
ROLLBACK;