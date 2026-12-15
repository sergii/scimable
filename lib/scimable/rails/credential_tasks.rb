# frozen_string_literal: true

require_relative "credential_store"

module Scimable
  module RailsIntegration
    module CredentialTasks
      module_function

      def install(dsl)
        dsl.instance_exec do
          namespace :credentials do
            desc "Create a scoped static bearer credential (one-time secret output)"
            task create: :environment do
              CredentialTasks.run!(:create)
            end
            desc "Revoke a scoped credential by public credential ID"
            task revoke: :environment do
              CredentialTasks.run!(:revoke)
            end
          end
        end
      end

      def run!(operation)
        # Operator identity must be supplied by trusted host code, not an ENV claim.
        ::Rails.application.reload_routes!
        config = ::Rails.application.config.x
        store = config.scimable_credential_store
        operator = config.scimable_credential_operator
        unless store.instance_of?(CredentialStore) && operator.respond_to?(:call)
          abort "Configure the credential repository and trusted operator provider"
        end
        scope = Scope.new(tenant_key: ENV.fetch("TENANT"), directory_key: ENV.fetch("DIRECTORY"))
        client_id = ENV.fetch("CLIENT_ID")
        operator_ref = operator.call(operation: operation, scope: scope, client_id: client_id)
        store.verify!
        if operation == :create
          issued = store.enrollment.issue(scope: scope, client_id: client_id, actor_ref: ENV.fetch("ACTOR_REF"),
            operator_ref: operator_ref, expires_at: Integer(ENV.fetch("EXPIRES_AT"), 10))
          # Deliberate one-time output. Never emit through the application logger.
          puts "credential_id=#{issued.credential_id}"
          puts "expires_at=#{issued.expires_at}"
          puts "token=#{issued.take_token!}"
        else
          store.enrollment.revoke(scope: scope, client_id: client_id, credential_id: ENV.fetch("CREDENTIAL_ID"), operator_ref: operator_ref)
          puts "Credential revoked"
        end
      rescue Scimable::Error, ArgumentError, KeyError, ::ActiveRecord::ActiveRecordError
        abort "Credential operation rejected"
      end
    end
  end
end
