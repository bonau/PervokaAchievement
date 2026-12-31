class AchievementsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  # Explicitly retain Redmine's default browser-session forgery protection.
  protect_from_forgery with: :exception, prepend: true
  before_action :require_login
  before_action :check_view_permission
  accept_api_auth :index, :show, :leaderboard

  def index
    @target_user = User.current
    load_achievements_for(@target_user)
    @user_setting = AchievementUserSetting.for(User.current)

    respond_to do |format|
      format.html
      format.json { render json: achievements_json(@target_user) }
    end
  end

  def show
    @target_user = User.visible(User.current).find(params[:id])
    unless can_view_profile?(@target_user)
      deny_access
      return
    end
    load_achievements_for(@target_user)

    respond_to do |format|
      format.html
      format.json { render json: achievements_json(@target_user) }
    end
  end

  def leaderboard
    users = User.visible(User.current).where(type: 'User', status: User::STATUS_ACTIVE)
                .where(id: Achievement.select(:user_id)).to_a
    totals = Achievement.totals_for(users.map(&:id), achievement_settings_cache)
    @leaderboard = users.filter_map do |user|
      score, count = totals[user.id]
      { user: user, score: score, count: count } if count
    end.sort_by { |entry| [-entry[:score], entry[:user].id] }

    respond_to do |format|
      # One query for the whole table, not one for each row.
      format.html { @public_profile_ids = AchievementUserSetting.public_user_ids }
      format.json { render json: leaderboard_json }
    end
  end

  def update_visibility
    AchievementUserSetting.update_visibility!(User.current, params[:public_profile] == '1')
    flash[:notice] = l(:notice_successful_update)
    redirect_to achievements_path
  end

  private

  def check_view_permission
    deny_access unless User.current.allowed_to?(:view_achievements, nil, global: true)
  end

  def can_view_profile?(user)
    return true if user == User.current
    return true if User.current.admin?
    user.visible?(User.current) && AchievementUserSetting.public_profile?(user)
  end

  def load_achievements_for(user)
    @all_definitions = Achievement.available_definitions.select do |definition|
      setting = achievement_settings_cache[definition.name]
      setting.nil? || setting.enabled?
    end
    @all_definitions += CustomAchievementRule.enabled.order(:id).to_a
    @user_achievements = user.achievements.includes(:custom_achievement_rule)
    @total_score = Achievement.known_score(@user_achievements, achievement_settings_cache)
    @unlocked_definitions = @user_achievements.map(&:definition).uniq
    @unlockable_definitions = @all_definitions - @unlocked_definitions

    @achievements_by_category = Achievement.categories.each_with_object({}) do |cat, hash|
      unlocked = @user_achievements.select { |a| Achievement.category_for(a) == cat }
      unlockable = @unlockable_definitions.select { |a| Achievement.category_for(a) == cat }
      hash[cat] = { unlocked: unlocked, unlockable: unlockable } if unlocked.any? || unlockable.any?
    end

    @progresses = AchievementProgress.where(user_id: user.id).index_by(&:achievement_type)
    @progresses.merge!(CustomAchievementReceipt.progresses_for(user, @unlockable_definitions))
  end

  # Exact type names, read once for each request. The views share it.
  def achievement_settings_cache
    @achievement_settings_cache ||= AchievementSetting.all.index_by(&:achievement_type)
  end

  def definition_json(definition)
    result = {
      type: definition.name,
      name: definition.parameter_name,
      category: definition.category,
      tier: definition.tier,
      points: definition.effective_points(achievement_settings_cache),
      tags: definition.tags,
      target_count: definition.target_count,
    }
    if definition.is_a?(CustomAchievementRule)
      result.merge!(title: definition.display_text(:title), description: definition.display_text(:description), quote: definition.display_text(:quote))
    end
    result
  end

  def achievement_json(achievement)
    definition_json(achievement.definition).merge(
      id: achievement.id,
      unlocked_at: achievement.created_at&.iso8601,
    )
  end

  def achievements_json(user)
    {
      user: { id: user.id, login: user.login, name: user.name },
      total_score: @total_score,
      unlocked: @user_achievements.map { |a| achievement_json(a) },
      locked: @unlockable_definitions.map { |definition|
        progress = @progresses[definition.name]
        definition_json(definition).merge(
          progress: progress ? { current: progress.current_count, target: progress.target_count, percentage: progress.percentage } : nil,
        )
      },
    }
  end

  def leaderboard_json
    {
      leaderboard: @leaderboard.map.with_index(1) { |entry, rank|
        {
          rank: rank,
          user: { id: entry[:user].id, login: entry[:user].login, name: entry[:user].name },
          score: entry[:score],
          achievement_count: entry[:count],
        }
      },
    }
  end
end
