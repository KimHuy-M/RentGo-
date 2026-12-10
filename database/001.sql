BEGIN;
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE SCHEMA rentgo;
SET LOCAL search_path=rentgo,public;
CREATE DOMAIN usd AS numeric(12,2) CHECK(value>=0 AND value<'Infinity'::numeric);
CREATE TABLE account(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), phone text UNIQUE NOT NULL, password_hash text NOT NULL, display_name text NOT NULL, telegram_phone text, locked boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE membership(person uuid REFERENCES account, role text CHECK(role IN ('customer','owner','admin')), granted_by uuid REFERENCES account, PRIMARY KEY(person,role));
CREATE TABLE access_event(id bigserial PRIMARY KEY,person uuid NOT NULL REFERENCES account,actor uuid REFERENCES account,action text NOT NULL,reason text NOT NULL,scope jsonb,at_time timestamptz DEFAULT now());
CREATE TABLE vehicle(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),owner_id uuid NOT NULL REFERENCES account,category text NOT NULL CHECK(category IN ('motorcycle','car','bicycle')),name text NOT NULL,registration text,location text NOT NULL,description text,rate usd NOT NULL CHECK(rate>0),listing text NOT NULL DEFAULT 'draft' CHECK(listing IN ('draft','pending','published','returned','rejected','hidden')),operational text NOT NULL DEFAULT 'available' CHECK(operational IN ('available','maintenance','inactive')),created_at timestamptz DEFAULT now());
CREATE INDEX fleet ON vehicle(owner_id);
CREATE TABLE photo(id bigserial PRIMARY KEY,vehicle_id uuid NOT NULL REFERENCES vehicle,object_key text NOT NULL,position int DEFAULT 0);
CREATE TABLE listing_review(id bigserial PRIMARY KEY,vehicle_id uuid NOT NULL REFERENCES vehicle,admin_id uuid NOT NULL REFERENCES account,decision text NOT NULL,reason text,at_time timestamptz DEFAULT now());
CREATE TABLE fee_policy(id bigserial PRIMARY KEY,vehicle_id uuid NOT NULL REFERENCES vehicle,percent numeric(5,2) NOT NULL CHECK(percent BETWEEN 0 AND 100),state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','approved','rejected','superseded')),reviewer uuid REFERENCES account,reviewed_at timestamptz, CHECK(state<>'approved' OR (reviewer IS NOT NULL AND reviewed_at IS NOT NULL)));
CREATE UNIQUE INDEX current_fee ON fee_policy(vehicle_id) WHERE state='approved';
CREATE TABLE hours(vehicle_id uuid REFERENCES vehicle,weekday int CHECK(weekday BETWEEN 1 AND 7),kind text CHECK(kind IN ('pickup','return')),opens time,closes time NOT NULL,PRIMARY KEY(vehicle_id,weekday,kind,opens),CHECK(opens<closes));
CREATE TABLE closure(id bigserial PRIMARY KEY,vehicle_id uuid NOT NULL REFERENCES vehicle,period daterange NOT NULL CHECK(NOT isempty(period)),reason text);
CREATE TABLE requirement(vehicle_id uuid REFERENCES vehicle,kind text,required boolean NOT NULL,PRIMARY KEY(vehicle_id,kind));
CREATE TABLE booking(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),customer uuid NOT NULL REFERENCES account,vehicle_id uuid NOT NULL REFERENCES vehicle,
 pickup timestamptz NOT NULL,dropoff timestamptz NOT NULL,rate usd NOT NULL CHECK(rate>0),fee_percent numeric(5,2) NOT NULL CHECK(fee_percent BETWEEN 0 AND 100),
 days int GENERATED ALWAYS AS (ceil(extract(epoch FROM (dropoff-pickup))/86400)::int) STORED,
 total usd GENERATED ALWAYS AS (rate*ceil(extract(epoch FROM (dropoff-pickup))/86400)) STORED,
 status text NOT NULL DEFAULT 'ST-01' CHECK(status IN ('ST-01','ST-02','ST-03','ST-04','ST-05','ST-06')),
 grace_minutes int NOT NULL DEFAULT 15 CHECK(grace_minutes>=0),grace_admin uuid REFERENCES account,long_rental_consent text,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(grace_minutes<=120 OR grace_admin IS NOT NULL),
 CHECK(dropoff-pickup>=interval '24 hours' AND (dropoff-pickup<=interval '720 hours' OR length(trim(coalesce(long_rental_consent,'')))>0)),
 CHECK(mod(extract(epoch FROM pickup),1800)=0 AND mod(extract(epoch FROM dropoff),1800)=0),
 EXCLUDE USING gist(vehicle_id WITH =,tstzrange(pickup,dropoff,'[)') WITH &&) WHERE(status IN ('ST-01','ST-02','ST-03')));
CREATE INDEX customer_history ON booking(customer,created_at DESC);
CREATE TABLE booking_event(id bigserial PRIMARY KEY,booking_id uuid NOT NULL REFERENCES booking,actor uuid REFERENCES account,kind text NOT NULL,before_data jsonb,after_data jsonb,evidence_key text,reason text,at_time timestamptz NOT NULL DEFAULT now());
CREATE INDEX timeline ON booking_event(booking_id,id);
CREATE FUNCTION snapshot() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 INSERT INTO rentgo.booking_event(booking_id,kind,before_data,after_data) VALUES(NEW.id,TG_OP,CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) END,to_jsonb(NEW));
 RETURN NEW;
END $$;
CREATE TRIGGER history AFTER INSERT OR UPDATE ON booking FOR EACH ROW EXECUTE FUNCTION snapshot();
CREATE TABLE cancellation(id bigserial PRIMARY KEY,booking_id uuid NOT NULL REFERENCES booking,requested_at timestamptz DEFAULT now(),fee usd NOT NULL,state text NOT NULL CHECK(state IN ('pending','free','paid','waived','withdrawn','expired')),reason text,settled_at timestamptz,CHECK(state<>'waived' OR length(trim(coalesce(reason,'')))>0));
CREATE UNIQUE INDEX pending_fee ON cancellation(booking_id) WHERE state='pending';
CREATE TABLE document(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),booking_id uuid NOT NULL REFERENCES booking,uploader uuid NOT NULL REFERENCES account,kind text NOT NULL,object_key text UNIQUE NOT NULL,mime text NOT NULL,bytes int NOT NULL CHECK(bytes BETWEEN 1 AND 10485760),pages int,delete_after timestamptz,hold boolean DEFAULT false,deleted_at timestamptz,created_at timestamptz DEFAULT now(),CHECK(mime<>'application/pdf' OR (pages IS NOT NULL AND pages BETWEEN 1 AND 5)));
CREATE TABLE download_log(id bigserial PRIMARY KEY,document_id uuid NOT NULL REFERENCES document,actor uuid NOT NULL REFERENCES account,allowed boolean NOT NULL,at_time timestamptz DEFAULT now());
CREATE TABLE handover(booking_id uuid REFERENCES booking,kind text CHECK(kind IN ('pickup','return')),actor uuid NOT NULL REFERENCES account,condition_notes text NOT NULL,identity_verified boolean NOT NULL,original_kind text NOT NULL CHECK(original_kind IN ('NID','passport')),acknowledgement text NOT NULL,actual_at timestamptz NOT NULL,PRIMARY KEY(booking_id,kind),CHECK(kind<>'pickup' OR identity_verified));
CREATE TABLE arrangement(id bigserial PRIMARY KEY,booking_id uuid NOT NULL REFERENCES booking,approved_by uuid NOT NULL REFERENCES account,kind text NOT NULL,amount usd NOT NULL,due_at timestamptz,agreement text NOT NULL,created_at timestamptz DEFAULT now());
CREATE TABLE ledger(id bigserial PRIMARY KEY,booking_id uuid NOT NULL REFERENCES booking,actor uuid NOT NULL REFERENCES account,kind text NOT NULL CHECK(kind IN ('received','refunded','late_charge','damage_charge','fee_received','price_credit')),amount usd NOT NULL CHECK(amount>0),reason text,reverses bigint UNIQUE REFERENCES ledger,at_time timestamptz NOT NULL DEFAULT now(),CHECK((reverses IS NULL AND kind NOT IN ('late_charge','damage_charge')) OR length(trim(coalesce(reason,'')))>0));
CREATE INDEX receipts ON ledger(booking_id);
CREATE FUNCTION validate_reversal() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.reverses IS NOT NULL AND NOT EXISTS(SELECT FROM rentgo.ledger WHERE id=NEW.reverses AND booking_id=NEW.booking_id AND kind=NEW.kind AND amount=NEW.amount AND reverses IS NULL) THEN RAISE EXCEPTION 'Invalid reversal'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER reversal BEFORE INSERT ON ledger FOR EACH ROW EXECUTE FUNCTION validate_reversal();
CREATE FUNCTION immutable_event() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'Append a correction instead'; END $$;
CREATE TRIGGER preserve_cash BEFORE UPDATE OR DELETE ON ledger FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE TRIGGER preserve_history BEFORE UPDATE OR DELETE ON booking_event FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE VIEW rental_balance AS SELECT b.id,b.total+coalesce(sum((CASE WHEN l.reverses IS NULL THEN 1 ELSE -1 END)*l.amount*(CASE WHEN l.kind IN ('received','price_credit') THEN -1 WHEN l.kind='fee_received' THEN 0 ELSE 1 END)),0) AS net_due FROM booking b LEFT JOIN ledger l ON b.id=l.booking_id WHERE b.status IN ('ST-01','ST-02','ST-03','ST-04') GROUP BY b.id;
CREATE TABLE review(booking_id uuid PRIMARY KEY REFERENCES booking,stars int NOT NULL CHECK(stars BETWEEN 1 AND 5),body text,hidden boolean DEFAULT false,created_at timestamptz DEFAULT now());
CREATE FUNCTION completed_only() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
 PERFORM 1 FROM rentgo.booking WHERE id=NEW.booking_id AND status='ST-04' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Complete rental first'; END IF; RETURN NEW; END $$;
CREATE TRIGGER eligible_review BEFORE INSERT OR UPDATE OF booking_id ON review FOR EACH ROW EXECUTE FUNCTION completed_only();
CREATE TABLE support_case(id bigserial PRIMARY KEY,booking_id uuid REFERENCES booking,review_id uuid REFERENCES review,reporter uuid NOT NULL REFERENCES account,handler uuid REFERENCES account,kind text NOT NULL,details text NOT NULL,state text DEFAULT 'open',outcome text,created_at timestamptz DEFAULT now());
CREATE TABLE case_note(id bigserial PRIMARY KEY,case_id bigint NOT NULL REFERENCES support_case,actor uuid NOT NULL REFERENCES account,channel text,notes text NOT NULL,evidence_key text,at_time timestamptz DEFAULT now());
CREATE TABLE device(token text PRIMARY KEY,person uuid NOT NULL REFERENCES account);
CREATE TABLE notification(id bigserial PRIMARY KEY,recipient uuid NOT NULL REFERENCES account,body text NOT NULL,link text,attempts int DEFAULT 0,read_at timestamptz,sent_at timestamptz,created_at timestamptz DEFAULT now());
CREATE INDEX inbox ON notification(recipient,created_at DESC);
CREATE FUNCTION reserve(p_customer uuid,p_vehicle uuid,a timestamptz,z timestamptz) RETURNS uuid LANGUAGE plpgsql SET search_path=rentgo,public AS $$
DECLARE result uuid; price usd; pct numeric; local_a timestamp:=a AT TIME ZONE 'Asia/Phnom_Penh'; local_z timestamp:=z AT TIME ZONE 'Asia/Phnom_Penh';
BEGIN
 PERFORM 1 FROM account u JOIN membership m ON m.person=u.id WHERE u.id=p_customer AND NOT u.locked AND m.role='customer' FOR UPDATE OF u;
 IF NOT FOUND THEN RAISE EXCEPTION 'Customer unavailable'; END IF;
 SELECT rate INTO STRICT price FROM vehicle WHERE id=p_vehicle AND listing='published' AND operational='available' FOR UPDATE;
 SELECT percent INTO STRICT pct FROM fee_policy WHERE vehicle_id=p_vehicle AND state='approved';
 IF a-statement_timestamp() NOT BETWEEN interval '1 hour' AND interval '720 hours' THEN RAISE EXCEPTION 'Invalid pickup lead'; END IF;
 IF NOT EXISTS(SELECT FROM hours WHERE vehicle_id=p_vehicle AND kind='pickup' AND weekday=extract(isodow FROM local_a) AND local_a::time BETWEEN opens AND closes)
 OR NOT EXISTS(SELECT FROM hours WHERE vehicle_id=p_vehicle AND kind='return' AND weekday=extract(isodow FROM local_z) AND local_z::time BETWEEN opens AND closes)
 OR EXISTS(SELECT FROM closure WHERE vehicle_id=p_vehicle AND period && daterange(local_a::date,local_z::date,'[]')) THEN RAISE EXCEPTION 'Outside availability'; END IF;
 INSERT INTO booking(customer,vehicle_id,pickup,dropoff,rate,fee_percent) VALUES(p_customer,p_vehicle,a,z,price,pct) RETURNING id INTO result;
 RETURN result;
END $$;
COMMIT;