defmodule Runners.Repo.Migrations.ReplacePostgisWithCoordinates do
  use Ecto.Migration

  def up do
    execute("""
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'runner_profiles'
          AND column_name = 'current_location'
      ) THEN
        ALTER TABLE runner_profiles
          ADD COLUMN IF NOT EXISTS current_lat double precision,
          ADD COLUMN IF NOT EXISTS current_lng double precision;

        UPDATE runner_profiles
        SET
          current_lat = ST_Y(current_location::geometry),
          current_lng = ST_X(current_location::geometry)
        WHERE current_location IS NOT NULL;

        DROP INDEX IF EXISTS runner_profiles_current_location_index;
        ALTER TABLE runner_profiles DROP COLUMN current_location;
      END IF;
    END $$;
    """)

    execute("""
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'tasks'
          AND column_name = 'dropoff_location'
      ) THEN
        ALTER TABLE tasks
          ADD COLUMN IF NOT EXISTS pickup_lat double precision,
          ADD COLUMN IF NOT EXISTS pickup_lng double precision,
          ADD COLUMN IF NOT EXISTS dropoff_lat double precision,
          ADD COLUMN IF NOT EXISTS dropoff_lng double precision;

        UPDATE tasks
        SET
          pickup_lat = ST_Y(pickup_location::geometry),
          pickup_lng = ST_X(pickup_location::geometry)
        WHERE pickup_location IS NOT NULL;

        UPDATE tasks
        SET
          dropoff_lat = ST_Y(dropoff_location::geometry),
          dropoff_lng = ST_X(dropoff_location::geometry)
        WHERE dropoff_location IS NOT NULL;

        ALTER TABLE tasks
          ALTER COLUMN dropoff_lat SET NOT NULL,
          ALTER COLUMN dropoff_lng SET NOT NULL;

        DROP INDEX IF EXISTS tasks_pickup_location_index;
        DROP INDEX IF EXISTS tasks_dropoff_location_index;
        ALTER TABLE tasks DROP COLUMN IF EXISTS pickup_location;
        ALTER TABLE tasks DROP COLUMN IF EXISTS dropoff_location;
      END IF;
    END $$;
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS runner_profiles_current_lat_current_lng_index
    ON runner_profiles (current_lat, current_lng)
    """)
  end

  def down do
    raise "PostGIS columns are not restored by this migration"
  end
end
