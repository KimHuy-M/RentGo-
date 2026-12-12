BEGIN;
SET LOCAL search_path=rentgo,public;

-- Vehicle photos are public catalogue media, kept separate from private
-- booking documents and their stricter retention/download rules.
ALTER TABLE photo ADD COLUMN mime text;
ALTER TABLE photo ADD COLUMN bytes integer CHECK(bytes BETWEEN 1 AND 10485760);
ALTER TABLE photo ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();

CREATE TABLE photo_file(
    photo_id bigint PRIMARY KEY REFERENCES photo ON DELETE CASCADE,
    body bytea NOT NULL
);

CREATE INDEX photo_vehicle_position ON photo(vehicle_id,position,id);
COMMIT;
