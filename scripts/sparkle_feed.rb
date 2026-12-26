# frozen_string_literal: true

# Sparkle 2.11 binds a signed channel to the apps it may update. LidPilot
# publishes one app per feed, so additional identifiers are ambiguous.
module SparkleFeed
  NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"

  def self.lidpilot_channel?(channel)
    identifiers = channel.elements.to_a.select { |node| node.name == "bundleIdentifier" }
    return false unless identifiers.length == 1

    identifier = identifiers.first
    identifier.namespace == NAMESPACE && !identifier.has_elements? &&
      identifier.texts.map(&:value).join.strip == "com.lidpilot.app"
  end
end
