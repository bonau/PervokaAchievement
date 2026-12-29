class MakeAchievementViewPermissionConfigurable < ActiveRecord::Migration[6.1]
  def up
    # Existing logged-in roles had access before this permission became
    # configurable. Preserve that access; admins can now revoke it explicitly.
    Role.where.not(builtin: Role::BUILTIN_ANONYMOUS).find_each do |role|
      role.add_permission!(:view_achievements) unless role.has_permission?(:view_achievements)
    end
  end

  def down
    # Do not overwrite administrator role changes on rollback. Older versions
    # treat this permission as public regardless of these stored role grants.
  end
end
