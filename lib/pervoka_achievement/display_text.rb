require 'cgi'

module PervokaAchievement
  module DisplayText
    # Existing strip_tags writes HTML-escaped entities into the database.
    # Decode one layer for plain-text presentation, NEVER mark the result safe.
    # The renderer escapes HTML; JSON and textContent need actual text.
    # Forms show decoded plain text. If the submitted display value is
    # unchanged, retain the prior encoded bytes rather than sanitize again.
    def self.unchanged?(stored, submitted)
      plain(stored).to_s == submitted.to_s
    end

    def self.plain(value)
      return nil if value.nil?

      String.new(CGI.unescapeHTML(value.to_s))
    end
  end
end
