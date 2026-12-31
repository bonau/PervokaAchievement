class AchievementUserSetting < ActiveRecord::Base
  belongs_to :user

  validates :user_id, presence: true, uniqueness: true

  def self.for(user)
    find_or_initialize_by(user_id: user.id)
  end

  def self.public_profile?(user)
    setting = find_by(user_id: user.id)
    setting&.public_profile? || false
  end

  # The lock on the user serializes two tabs that save the first setting.
  def self.update_visibility!(user, public_profile)
    transaction do
      User.lock.find(user.id)
      self.for(user).update!(public_profile: public_profile)
    end
  end

  def self.public_user_ids
    where(public_profile: true).pluck(:user_id).to_set
  end
end
