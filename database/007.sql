BEGIN;
SET LOCAL search_path=rentgo,public;

-- A closure can affect only pickup, only return, or both handover windows.
ALTER TABLE closure ADD COLUMN kind text NOT NULL DEFAULT 'both' CHECK(kind IN ('pickup','return','both'));

CREATE OR REPLACE FUNCTION reserve(p_customer uuid,p_vehicle uuid,a timestamptz,z timestamptz) RETURNS uuid LANGUAGE plpgsql SET search_path=rentgo,public AS $$
DECLARE result uuid; price usd; pct numeric; local_a timestamp:=a AT TIME ZONE 'Asia/Phnom_Penh'; local_z timestamp:=z AT TIME ZONE 'Asia/Phnom_Penh';
BEGIN
 PERFORM 1 FROM account u JOIN membership m ON m.person=u.id WHERE u.id=p_customer AND NOT u.locked AND m.role='customer' FOR UPDATE OF u;
 IF NOT FOUND THEN RAISE EXCEPTION 'Customer unavailable'; END IF;
 SELECT rate INTO STRICT price FROM vehicle WHERE id=p_vehicle AND listing='published' AND operational='available' FOR UPDATE;
 SELECT percent INTO STRICT pct FROM fee_policy WHERE vehicle_id=p_vehicle AND state='approved';
 IF a-statement_timestamp() NOT BETWEEN interval '1 hour' AND interval '720 hours' THEN RAISE EXCEPTION 'Invalid pickup lead'; END IF;
 IF NOT EXISTS(SELECT FROM hours WHERE vehicle_id=p_vehicle AND kind='pickup' AND weekday=extract(isodow FROM local_a) AND local_a::time BETWEEN opens AND closes)
 OR NOT EXISTS(SELECT FROM hours WHERE vehicle_id=p_vehicle AND kind='return' AND weekday=extract(isodow FROM local_z) AND local_z::time BETWEEN opens AND closes)
 OR EXISTS(SELECT FROM closure WHERE vehicle_id=p_vehicle AND ((kind IN ('pickup','both') AND period @> local_a::date) OR (kind IN ('return','both') AND period @> local_z::date))) THEN RAISE EXCEPTION 'Outside availability'; END IF;
 INSERT INTO booking(customer,vehicle_id,pickup,dropoff,rate,fee_percent) VALUES(p_customer,p_vehicle,a,z,price,pct) RETURNING id INTO result;
 RETURN result;
END $$;
COMMIT;
