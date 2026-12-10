-- Run only in a disposable database, as its owner. The application role
-- must be a separate non-owner, non-superuser, without BYPASSRLS.
CREATE SCHEMA scim_lab;
CREATE TABLE scim_lab.users (
  tenant text COLLATE "C" NOT NULL, directory text COLLATE "C" NOT NULL,
  id text COLLATE "C" NOT NULL, user_name text NOT NULL,
  name_key text COLLATE "C" NOT NULL, active boolean NOT NULL,
  PRIMARY KEY (tenant, directory, id), UNIQUE (tenant, directory, name_key)
);
CREATE TABLE scim_lab.groups (
  tenant text COLLATE "C" NOT NULL, directory text COLLATE "C" NOT NULL,
  id text COLLATE "C" NOT NULL, display_name text NOT NULL,
  name_key text COLLATE "C" NOT NULL,
  PRIMARY KEY (tenant, directory, id)
);
CREATE INDEX group_names ON scim_lab.groups (tenant, directory, name_key, id);
CREATE TABLE scim_lab.memberships (
  tenant text COLLATE "C" NOT NULL, directory text COLLATE "C" NOT NULL,
  group_id text COLLATE "C" NOT NULL, user_id text COLLATE "C" NOT NULL,
  PRIMARY KEY (tenant, directory, group_id, user_id),
  FOREIGN KEY (tenant, directory, group_id) REFERENCES scim_lab.groups ON DELETE CASCADE,
  FOREIGN KEY (tenant, directory, user_id) REFERENCES scim_lab.users ON DELETE CASCADE
);
CREATE INDEX membership_users ON scim_lab.memberships (tenant, directory, user_id, group_id);
DO $$
DECLARE table_name text;
BEGIN
  FOREACH table_name IN ARRAY ARRAY['users', 'groups', 'memberships'] LOOP
    EXECUTE format('ALTER TABLE scim_lab.%I ENABLE ROW LEVEL SECURITY', table_name);
    EXECUTE format('ALTER TABLE scim_lab.%I FORCE ROW LEVEL SECURITY', table_name);
    EXECUTE format('CREATE POLICY directory_scope ON scim_lab.%I USING (tenant = current_setting(''scim_lab.tenant'', true) AND directory = current_setting(''scim_lab.directory'', true)) WITH CHECK (tenant = current_setting(''scim_lab.tenant'', true) AND directory = current_setting(''scim_lab.directory'', true))', table_name);
  END LOOP;
END $$;
