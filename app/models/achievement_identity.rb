# Permanent ownership of a 1.x achievement type by one plugin definition key.
# Written only by Api.adopt_type! from the owning plugin's migration. A row is
# never changed or reassigned, also when that plugin is removed or renamed.
class AchievementIdentity < ActiveRecord::Base
  validates :definition_key, :stored_type, :stored_type_key, presence: true

  def self.bindings
    pluck(:definition_key, :stored_type).to_h
  end

  def self.adopt!(definition_key, stored_type)
    transaction(requires_new: true) do
      existing = where(definition_key: definition_key)
                 .or(where(stored_type_key: stored_type.downcase)).to_a
      next confirm!(existing, definition_key, stored_type) if existing.any?

      ensure_exact_history!(stored_type)
      create!(definition_key: definition_key, stored_type: stored_type, stored_type_key: stored_type.downcase)
    end
  rescue ActiveRecord::RecordNotUnique
    raise ArgumentError, 'this achievement identity was adopted concurrently'
  end

  def readonly?
    persisted?
  end

  def self.confirm!(existing, definition_key, stored_type)
    match = existing.find { |row| row.definition_key == definition_key && row.stored_type == stored_type }
    return match if match && existing.one?

    raise ArgumentError, 'this achievement identity already belongs to another definition or type'
  end
  private_class_method :confirm!

  # Some databases compare strings without case. Adopting a type while rows
  # that differ only in case exist would merge two identities there.
  def self.ensure_exact_history!(stored_type)
    sources = { Achievement => 'type', AchievementSetting => 'achievement_type',
                AchievementProgress => 'achievement_type' }
    ambiguous = sources.any? do |model, name|
      column = "#{model.quoted_table_name}.#{connection.quote_column_name(name)}"
      exact = connection.adapter_name.match?(/mysql|trilogy/i) ? "BINARY #{column}" : column
      model.unscoped.where("LOWER(#{column}) = ? AND #{exact} <> ?", stored_type.downcase, stored_type).exists?
    end
    raise ArgumentError, 'stored types that differ only in letter case must be resolved first' if ambiguous
  end
  private_class_method :ensure_exact_history!
end
