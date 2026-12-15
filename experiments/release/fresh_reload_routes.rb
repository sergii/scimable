# frozen_string_literal: true

Rails.application.routes.draw do
  %i[dedicated embedded].each do |mode|
    mount ->(env) { Rails.application.config.x.scimable_reload_mounts.fetch(mode).call(env) }, at: "/#{mode}"
  end
end
