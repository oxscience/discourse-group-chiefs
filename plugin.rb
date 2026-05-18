# frozen_string_literal: true

# name: discourse-group-chiefs
# about: Wiederkehrende Audit-Reports an Gruppen-Chiefs per DM
# version: 0.1.0
# authors: Pat (Out Of The Box Science)
# url: https://github.com/oxscience/discourse-group-chiefs
# required_version: 2.7.0

enabled_site_setting :group_chiefs_enabled

register_asset "stylesheets/group-chiefs.scss"

GROUP_CHIEFS_PLUGIN_NAME = "discourse-group-chiefs"

# Custom Fields auf Group — werden via PluginStore-aehnlichem Hash gespeichert
%w[chief_user_id audit_enabled audit_frequency last_audit_sent_at audit_template].each do |field|
  Group.register_custom_field_type(field, :string) if field == "audit_frequency" || field == "audit_template"
end

after_initialize do
  # ── Model ─────────────────────────────────────────────
  class ::GroupChiefAudit < ActiveRecord::Base
    self.table_name = "group_chief_audits"

    belongs_to :group
    belongs_to :chief, class_name: "User", foreign_key: :chief_id
    belongs_to :topic, optional: true
    belongs_to :post,  optional: true

    validates :group_id, presence: true
    validates :chief_id, presence: true
    validates :sent_at,  presence: true

    scope :recent,        -> { order(sent_at: :desc) }
    scope :for_group,     ->(g) { where(group_id: g.is_a?(Group) ? g.id : g) }
    scope :successful,    -> { where(status: "sent") }
  end

  # ── Group Custom Field Extension ─────────────────────
  # Macht audit_* Felder im Group-Edit-Formular bearbeitbar
  %w[chief_user_id audit_enabled audit_frequency audit_template last_audit_sent_at].each do |field|
    Group.preloaded_custom_field_names << field
    register_editable_group_custom_field(field.to_sym) if defined?(register_editable_group_custom_field)
  end

  # Convenience-Methods auf Group
  add_to_class(:group, :chief_user) do
    uid = custom_fields["chief_user_id"]
    return nil if uid.blank?
    User.find_by(id: uid.to_i)
  end

  add_to_class(:group, :audit_enabled?) do
    custom_fields["audit_enabled"].to_s == "true"
  end

  add_to_class(:group, :audit_frequency) do
    (custom_fields["audit_frequency"].presence || "weekly").to_s
  end

  add_to_class(:group, :audit_interval) do
    case audit_frequency
    when "weekly"    then 7.days
    when "biweekly"  then 14.days
    when "monthly"   then 30.days
    else 7.days
    end
  end

  add_to_class(:group, :last_audit_sent_at) do
    val = custom_fields["last_audit_sent_at"]
    return nil if val.blank?
    Time.zone.parse(val.to_s) rescue nil
  end

  add_to_class(:group, :audit_due?) do
    return false unless audit_enabled?
    return false if chief_user.blank?
    last = last_audit_sent_at
    return true if last.nil?
    Time.zone.now >= (last + audit_interval)
  end

  # ── Service: ReportBuilder ───────────────────────────
  module ::GroupChiefs
    class ReportBuilder
      attr_reader :group, :period_start, :period_end, :metrics

      def initialize(group, period_start: nil, period_end: nil)
        @group        = group
        @period_end   = period_end || Time.zone.now
        @period_start = period_start || default_period_start
        @metrics      = {}
      end

      def build
        @metrics = {
          period: {
            start: period_start.iso8601,
            end:   period_end.iso8601,
            label: period_label,
          },
          members:      members_metrics,
          activity:     activity_metrics,
          contributors: top_contributors,
          inactive:     inactive_members,
          topics:       hot_topics,
          trust_levels: trust_level_distribution,
        }
        self
      end

      def to_markdown
        GroupChiefs::MarkdownRenderer.new(self).render
      end

      private

      def default_period_start
        last = group.last_audit_sent_at
        return last if last && last < period_end
        period_end - group.audit_interval
      end

      def period_label
        "#{I18n.l(period_start.to_date, format: :default)} - #{I18n.l(period_end.to_date, format: :default)}"
      rescue StandardError
        "#{period_start.to_date} - #{period_end.to_date}"
      end

      def members_metrics
        current = group.users.count
        joined  = GroupHistory
          .where(group_id: group.id, action: GroupHistory.actions[:add_user_to_group])
          .where(created_at: period_start..period_end)
          .count
        left = GroupHistory
          .where(group_id: group.id, action: GroupHistory.actions[:remove_user_from_group])
          .where(created_at: period_start..period_end)
          .count

        { total: current, joined: joined, left: left }
      end

      def activity_metrics
        user_ids = group.users.pluck(:id)
        return { topics: 0, posts: 0, likes: 0 } if user_ids.empty?

        posts = Post
          .where(user_id: user_ids)
          .where(created_at: period_start..period_end)
          .where(post_type: Post.types[:regular])

        topics = Topic
          .where(user_id: user_ids)
          .where(created_at: period_start..period_end)
          .where(archetype: Archetype.default)
          .count

        likes = PostAction
          .joins(:post)
          .where(post_action_type_id: PostActionType.types[:like])
          .where(posts: { user_id: user_ids })
          .where(post_actions: { created_at: period_start..period_end })
          .count

        { topics: topics, posts: posts.count, likes: likes }
      end

      def top_contributors
        limit = SiteSetting.group_chiefs_top_contributors_count
        user_ids = group.users.pluck(:id)
        return [] if user_ids.empty?

        rows = Post
          .where(user_id: user_ids)
          .where(created_at: period_start..period_end)
          .where(post_type: Post.types[:regular])
          .group(:user_id)
          .order(Arel.sql("COUNT(*) DESC"))
          .limit(limit)
          .pluck(:user_id, Arel.sql("COUNT(*) AS post_count"))

        users_by_id = User.where(id: rows.map(&:first)).index_by(&:id)
        likes_by_user = PostAction
          .joins(:post)
          .where(post_action_type_id: PostActionType.types[:like])
          .where(posts: { user_id: rows.map(&:first) })
          .where(post_actions: { created_at: period_start..period_end })
          .group("posts.user_id")
          .count

        rows.map do |user_id, post_count|
          user = users_by_id[user_id]
          next nil unless user
          { username: user.username, name: user.name, posts: post_count, likes: likes_by_user[user_id].to_i }
        end.compact
      end

      def inactive_members
        threshold_days = SiteSetting.group_chiefs_inactive_days_threshold
        threshold_at   = threshold_days.days.ago

        group.users
          .where("users.last_seen_at < ? OR users.last_seen_at IS NULL", threshold_at)
          .order(:last_seen_at)
          .limit(10)
          .map do |u|
            days = u.last_seen_at ? ((Time.zone.now - u.last_seen_at) / 1.day).to_i : nil
            { username: u.username, name: u.name, days_inactive: days, last_seen_at: u.last_seen_at&.iso8601 }
          end
      end

      def hot_topics
        limit = SiteSetting.group_chiefs_top_topics_count
        user_ids = group.users.pluck(:id)
        return [] if user_ids.empty?

        Topic
          .where(user_id: user_ids)
          .where(created_at: period_start..period_end)
          .where(archetype: Archetype.default)
          .order(reply_count: :desc, like_count: :desc)
          .limit(limit)
          .pluck(:id, :title, :slug, :reply_count, :like_count)
          .map do |id, title, slug, replies, likes|
            { id: id, title: title, slug: slug, replies: replies, likes: likes }
          end
      end

      def trust_level_distribution
        group.users.group(:trust_level).count.transform_keys(&:to_i)
      end
    end

    # ── Service: MarkdownRenderer ────────────────────────
    class MarkdownRenderer
      def initialize(report)
        @report = report
        @group  = report.group
        @m      = report.metrics
      end

      def render
        sections = [
          header,
          numbers_section,
          contributors_section,
          inactive_section,
          topics_section,
          actions_section,
          footer,
        ].compact.reject(&:empty?)

        sections.join("\n\n")
      end

      private

      def t(key, **vars)
        I18n.t("group_chiefs.pm.#{key}", **vars)
      end

      def header
        "## #{t('sections.numbers')}"
      end

      def numbers_section
        members = @m[:members]
        activity = @m[:activity]
        inactive_count = @m[:inactive].size
        threshold = SiteSetting.group_chiefs_inactive_days_threshold

        lines = [
          "- " + t("metrics.members", count: members[:total], joined: members[:joined], left: members[:left]),
          "- " + t("metrics.topics_replies", topics: activity[:topics], replies: activity[:posts], likes: activity[:likes]),
          "- " + t("metrics.inactive_count", days: threshold, count: inactive_count),
        ]
        lines.join("\n")
      end

      def contributors_section
        rows = @m[:contributors]
        return "## #{t('sections.contributors')}\n\n#{t('empty_states.no_contributors')}" if rows.empty?

        items = rows.each_with_index.map do |c, i|
          "#{i + 1}. @#{c[:username]} - #{c[:posts]} Posts, #{c[:likes]} Likes"
        end
        "## #{t('sections.contributors')}\n\n" + items.join("\n")
      end

      def inactive_section
        rows = @m[:inactive]
        return "## #{t('sections.inactive')}\n\n#{t('empty_states.no_inactive')}" if rows.empty?

        items = rows.first(5).map do |u|
          days = u[:days_inactive] ? "letzter Login vor #{u[:days_inactive]} Tagen" : "noch nie eingeloggt"
          "- @#{u[:username]} - #{days}"
        end
        "## #{t('sections.inactive')}\n\n" + items.join("\n")
      end

      def topics_section
        rows = @m[:topics]
        return "## #{t('sections.topics')}\n\n#{t('empty_states.no_topics')}" if rows.empty?

        items = rows.each_with_index.map do |topic, i|
          url = "#{Discourse.base_url}/t/#{topic[:slug]}/#{topic[:id]}"
          "#{i + 1}. [#{topic[:title]}](#{url}) - #{topic[:replies]} Antworten, #{topic[:likes]} Likes"
        end
        "## #{t('sections.topics')}\n\n" + items.join("\n")
      end

      def actions_section
        actions = I18n.t("group_chiefs.pm.actions_default")
        items = actions.is_a?(Array) ? actions.map { |a| "- #{a}" }.join("\n") : ""
        "## #{t('sections.actions')}\n\n#{items}"
      end

      def footer
        settings_url = "#{Discourse.base_url}/g/#{@group.name}/manage/interaction"
        "---\n_#{t('sections.footer', settings_link: "[Gruppen-Admin](#{settings_url})")}_"
      end
    end

    # ── Service: DmSender ────────────────────────────────
    class DmSender
      def initialize(group, chief, report)
        @group  = group
        @chief  = chief
        @report = report
      end

      def send!
        title = build_title
        body  = @report.to_markdown

        post = PostCreator.create!(
          Discourse.system_user,
          title: title,
          raw: body,
          archetype: Archetype.private_message,
          target_usernames: [@chief.username],
          skip_validations: true,
        )

        audit = GroupChiefAudit.create!(
          group_id: @group.id,
          chief_id: @chief.id,
          sent_at:  Time.zone.now,
          topic_id: post.topic_id,
          post_id:  post.id,
          metrics:  @report.metrics,
          status:   "sent",
        )

        @group.custom_fields["last_audit_sent_at"] = Time.zone.now.iso8601
        @group.save_custom_fields

        Rails.logger.info(
          "[GroupChiefs] Sent audit: group=#{@group.name} chief=#{@chief.username} audit_id=#{audit.id}",
        )

        audit
      rescue => e
        Rails.logger.error("[GroupChiefs] Failed audit: group=#{@group.name} error=#{e.message}")
        GroupChiefAudit.create!(
          group_id: @group.id,
          chief_id: @chief.id,
          sent_at:  Time.zone.now,
          metrics:  @report&.metrics || {},
          status:   "failed",
          error_message: e.message[0, 1000],
        )
        raise
      end

      private

      def build_title
        prefix = SiteSetting.group_chiefs_pm_title_prefix
        name   = @group.full_name.presence || @group.name
        period = @report.metrics.dig(:period, :label) || ""
        I18n.t("group_chiefs.pm.title", prefix: prefix, group_name: name, period: period)
      end
    end
  end

  # ── Controller: Admin-Endpoints ───────────────────────
  class ::GroupChiefsAdminController < ::ApplicationController
    requires_plugin GROUP_CHIEFS_PLUGIN_NAME
    before_action :ensure_logged_in

    # PUT /group-chiefs/:group_id/settings
    # Setzt chief_user_id, audit_enabled, audit_frequency
    def update_settings
      group = Group.find(params[:group_id])
      authorize!(group)

      if params.key?(:audit_enabled)
        group.custom_fields["audit_enabled"] = params[:audit_enabled].to_s == "true"
      end

      if params.key?(:audit_frequency)
        freq = params[:audit_frequency].to_s
        unless %w[weekly biweekly monthly].include?(freq)
          return render json: { error: "Invalid frequency" }, status: 422
        end
        group.custom_fields["audit_frequency"] = freq
      end

      if params.key?(:chief_user_id)
        chief_id = params[:chief_user_id].presence
        if chief_id
          chief = User.find_by(id: chief_id.to_i)
          return render json: { error: "Chief user not found" }, status: 404 unless chief

          if SiteSetting.group_chiefs_chief_must_be_owner && !group.group_users.exists?(user_id: chief.id, owner: true)
            return render json: { error: "Chief must be a group owner" }, status: 422
          end

          group.custom_fields["chief_user_id"] = chief.id.to_s
        else
          group.custom_fields["chief_user_id"] = nil
        end
      end

      group.save_custom_fields

      render json: serialize_settings(group)
    end

    # GET /group-chiefs/:group_id/settings
    def show_settings
      group = Group.find(params[:group_id])
      authorize!(group, write: false)
      render json: serialize_settings(group)
    end

    # POST /group-chiefs/:group_id/send_now
    def send_now
      group = Group.find(params[:group_id])
      authorize!(group)

      chief = group.chief_user
      return render json: { error: "No chief set" }, status: 422 unless chief
      if group.users.count < SiteSetting.group_chiefs_min_members
        return render json: { error: "Group has fewer than #{SiteSetting.group_chiefs_min_members} members" }, status: 422
      end

      report = GroupChiefs::ReportBuilder.new(group).build
      audit  = GroupChiefs::DmSender.new(group, chief, report).send!

      render json: { success: true, audit_id: audit.id, topic_id: audit.topic_id }
    end

    # GET /group-chiefs/:group_id/history
    def history
      group = Group.find(params[:group_id])
      authorize!(group, write: false)

      audits = GroupChiefAudit.for_group(group).recent.limit(20).map do |a|
        {
          id: a.id,
          sent_at: a.sent_at.iso8601,
          chief: { id: a.chief_id, username: a.chief&.username },
          topic_id: a.topic_id,
          status: a.status,
          error: a.error_message,
          metrics_summary: {
            members_total: a.metrics.dig("members", "total") || a.metrics.dig(:members, :total),
            posts: a.metrics.dig("activity", "posts") || a.metrics.dig(:activity, :posts),
          },
        }
      end

      render json: { audits: audits }
    end

    private

    def authorize!(group, write: true)
      return if current_user&.admin?
      is_owner = group.group_users.exists?(user_id: current_user&.id, owner: true)
      raise Discourse::InvalidAccess unless is_owner
    end

    def serialize_settings(group)
      {
        group_id: group.id,
        group_name: group.name,
        audit_enabled: group.audit_enabled?,
        audit_frequency: group.audit_frequency,
        chief: group.chief_user ? { id: group.chief_user.id, username: group.chief_user.username, name: group.chief_user.name } : nil,
        last_audit_sent_at: group.last_audit_sent_at&.iso8601,
        member_count: group.users.count,
        owners: group.group_users.where(owner: true).includes(:user).map { |gu|
          { id: gu.user.id, username: gu.user.username, name: gu.user.name }
        },
        min_members_required: SiteSetting.group_chiefs_min_members,
        chief_must_be_owner: SiteSetting.group_chiefs_chief_must_be_owner,
      }
    end
  end

  # ── Routes ────────────────────────────────────────────
  Discourse::Application.routes.append do
    get  "/group-chiefs/:group_id/settings"  => "group_chiefs_admin#show_settings"
    put  "/group-chiefs/:group_id/settings"  => "group_chiefs_admin#update_settings"
    post "/group-chiefs/:group_id/send_now"  => "group_chiefs_admin#send_now"
    get  "/group-chiefs/:group_id/history"   => "group_chiefs_admin#history"
  end

  # ── Scheduled Job ─────────────────────────────────────
  module ::Jobs
    class GroupAuditReports < ::Jobs::Scheduled
      every 1.hour

      def execute(args)
        return unless SiteSetting.group_chiefs_enabled

        min_members = SiteSetting.group_chiefs_min_members

        Group.where(automatic: false).find_each do |group|
          next unless group.audit_due?
          next if group.users.count < min_members

          chief = group.chief_user
          next unless chief

          if SiteSetting.group_chiefs_chief_must_be_owner
            is_owner = group.group_users.exists?(user_id: chief.id, owner: true)
            unless is_owner
              Rails.logger.warn("[GroupChiefs] Skip: chief #{chief.username} not owner of #{group.name}")
              next
            end
          end

          begin
            report = GroupChiefs::ReportBuilder.new(group).build
            GroupChiefs::DmSender.new(group, chief, report).send!
          rescue => e
            Rails.logger.error("[GroupChiefs] Job error for group=#{group.name}: #{e.message}")
          end
        end
      end
    end
  end
end
