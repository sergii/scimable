# frozen_string_literal: true

module GroupContractFixture
  def group_contract_scopes
    { primary: Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      foreign_tenant: Scimable::Scope.new(tenant_key: "b", directory_key: "one"),
      sibling_directory: Scimable::Scope.new(tenant_key: "a", directory_key: "two") }
  end

  def group_contract_members
    { shared: "shared", local: "local", foreign: "foreign", sibling: "remote", missing: "absent" }
  end

  def group_contract_users(scopes)
    { scopes.fetch(:primary) => %w[shared local], scopes.fetch(:foreign_tenant) => %w[shared foreign],
      scopes.fetch(:sibling_directory) => %w[shared remote] }
  end
end
