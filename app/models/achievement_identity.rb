# Permanent ownership of a 1.x achievement type by one plugin definition key.
# Written only by Api.adopt_type! from the owning plugin's migration. A row is
# never changed or reassigned, also when that plugin is removed or renamed.
class AchievementIdentity < ActiveRecord::Base
  validates :definition_key, :stored_type, :stored_type_key, presence: true

  def self.bindings
    pluck(:definition_key, :stored_type).to_h
  end

  # Redmine migrates plugins in the order of their IDs, so the migration that
  # adopts a type may run before this plugin's own. Both use this definition,
  # and whichever runs second finds the table in place.
  def self.ensure_table!
    return if connection.table_exists?(table_name)

    connection.create_table(table_name) do |t|
      t.string :definition_key, limit: 100, null: false
      t.string :stored_type, limit: 100, null: false
      # Lowercase copy: the same collision rule on every database collation.
      t.string :stored_type_key, limit: 100, null: false
      t.datetime :created_at, null: false
      t.index :definition_key, unique: true, name: 'idx_achievement_identity_key'
      t.index :stored_type_key, unique: true, name: 'idx_achievement_identity_type'
    end
    reset_column_information
  end

  def self.adopt!(definition_key, stored_type)
    ensure_table!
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
      # A new installation may not have these tables yet, and so no history.
      next false unless connection.table_exists?(model.table_name)

      column = "#{model.quoted_table_name}.#{connection.quote_column_name(name)}"
      exact = connection.adapter_name.match?(/mysql|trilogy/i) ? "BINARY #{column}" : column
      model.unscoped.where("LOWER(#{column}) = ? AND #{exact} <> ?", stored_type.downcase, stored_type).exists?
    end
    raise ArgumentError, 'stored types that differ only in letter case must be resolved first' if ambiguous
  end
  private_class_method :ensure_exact_history!
end
