class AdminCustomAchievementsController < ApplicationController
  protect_from_forgery with: :exception, prepend: true
  before_action :require_admin
  before_action :find_rule, only: [:edit, :update]
  layout 'admin'

  def index
    @rules = CustomAchievementRule.order(:id).limit(501).to_a
    @over_limit_events = CustomAchievementRule.enabled.group(:event_name)
      .having('COUNT(*) > ?', PervokaAchievement::RuleCatalog::MAX_ACTIVE_PER_EVENT).count
  end

  def new
    @rule = CustomAchievementRule.new(event_name: 'issue.created', condition_json: '{"always":true}')
  end

  def create
    @rule = CustomAchievementRule.new(rule_params)
    if @rule.save
      flash[:notice] = l(:notice_successful_create)
      redirect_to edit_admin_custom_achievement_path(@rule)
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    # Serialize disable/re-enable against evaluation. Already-committed
    # awards are preserved; a disabled rule cannot consume queued events.
    saved = @rule.with_lock do
      updates = rule_params
      %i[title description quote].each do |field|
        next unless updates.key?(field)
        updates.delete(field) if PervokaAchievement::DisplayText.unchanged?(@rule[field], updates[field])
      end
      @rule.update(updates)
    end
    if saved
      flash[:notice] = l(:notice_successful_update)
      redirect_to edit_admin_custom_achievement_path(@rule)
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def find_rule
    @rule = CustomAchievementRule.find(params[:id])
  end

  def rule_params
    params.require(:custom_achievement_rule).permit(:title, :description, :quote, :category, :tier,
      :points, :event_name, :condition_json, :target_count, :enabled)
  end
end
