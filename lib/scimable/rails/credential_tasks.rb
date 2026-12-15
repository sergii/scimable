# frozen_string_literal: true

require_relative "credential_store"
require "json"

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
            desc "List scoped credential metadata (no secrets or fingerprints)"
            task list: :environment do
              CredentialTasks.run!(:list)
            end
            desc "Rotate a scoped credential with bounded overlap"
            task rotate: :environment do
              CredentialTasks.run!(:rotate)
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
        binding = { scope: scope, client_id: client_id, operator_ref: operator_ref }
        case operation
        when :create, :rotate
          args = binding.merge(actor_ref: ENV.fetch("ACTOR_REF"), expires_at: Integer(ENV.fetch("EXPIRES_AT"), 10))
          issued = if operation == :create
            store.enrollment.issue(**args)
          else
            store.enrollment.rotate(**args, credential_id: ENV.fetch("CREDENTIAL_ID"), grace_seconds: Integer(ENV.fetch("GRACE_SECONDS"), 10))
          end
          # Deliberate one-time output. Never emit through the application logger.
          puts "credential_id=#{issued.credential_id}"
          puts "expires_at=#{issued.expires_at}"
          puts "token=#{issued.take_token!}"
        when :list
          puts JSON.generate(store.list(**binding, after: ENV["AFTER"], limit: Integer(ENV.fetch("LIMIT", "100"), 10)))
        when :revoke
          store.enrollment.revoke(**binding, credential_id: ENV.fetch("CREDENTIAL_ID"))
          puts "Credential revoked"
        else
          raise InvalidRequest, "Unsupported credential operation"
        end
      rescue Scimable::Error, ArgumentError, KeyError, ::ActiveRecord::ActiveRecordError
        abort "Credential operation rejected"
      end
    end
  end
end
