# frozen_string_literal: true

class CreateGroupChiefAudits < ActiveRecord::Migration[7.0]
  def change
    create_table :group_chief_audits do |t|
      t.integer  :group_id,    null: false
      t.integer  :chief_id,    null: false
      t.datetime :sent_at,     null: false
      t.integer  :post_id                 # Discourse post (PM) ID, optional
      t.integer  :topic_id                # PM topic ID, optional
      t.jsonb    :metrics,     default: {}, null: false
      t.string   :status,      default: "sent", null: false
      t.text     :error_message
      t.timestamps
    end

    add_index :group_chief_audits, :group_id,
              name: "idx_group_chief_audits_group_id"
    add_index :group_chief_audits, :chief_id,
              name: "idx_group_chief_audits_chief_id"
    add_index :group_chief_audits, :sent_at,
              name: "idx_group_chief_audits_sent_at"
    add_index :group_chief_audits, %i[group_id sent_at],
              name: "idx_group_chief_audits_group_sent"
  end
end
