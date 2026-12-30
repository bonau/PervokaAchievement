require 'cgi'

module PervokaAchievement
  module DisplayText
    # Existing strip_tags writes HTML-escaped entities into the database.
    # Decode one layer for plain-text presentation, NEVER mark the result safe.
    # The renderer escapes HTML; JSON and textContent need actual text.
    def self.plain(value)
      return nil if value.nil?

      String.new(CGI.unescapeHTML(value.to_s))
    end
  end
end
