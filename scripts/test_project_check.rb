#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "xcodeproj"

# Exercise the same project graph used by --check without changing a checkout,
# a user's workspace settings or the signed artifacts.
Dir.mktmpdir("lidpilot-project-check-") do |dir|
  # A release checkout can include both Unicode and literal glob characters.
  root = File.join(dir, "LidPilot [candidate] π")
  %w[App AppTests CLI Helper Config Version.xcconfig scripts/generate-project.rb
     LidPilot.xcodeproj/project.pbxproj LidPilot.xcodeproj/xcshareddata/xcschemes/LidPilot.xcscheme
     LidPilot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved].each do |path|
    dest = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(dest))
    FileUtils.cp_r(path, dest)
  end
  generate = lambda do |*arguments|
    Open3.capture2e({ "LC_ALL" => "C" }, RbConfig.ruby, "scripts/generate-project.rb", *arguments, chdir: root)
  end
  project = Xcodeproj::Project.open(File.join(root, "LidPilot.xcodeproj"))
  app = project.targets.find { |target| target.name == "LidPilot" }
  check = lambda do |failure = nil|
    project.save
    log, result = generate.call("--check")
    if failure
      raise "expected rejection (#{failure}), got #{log}" unless !result.success? && log.include?(failure)
    else
      raise "valid project was rejected: #{log}" unless result.success?
    end
  end

  check.call
  ["lidpilot CLI", "LidPilotHelper"].each do |name|
    item = app.copy_files_build_phases.find { |phase| phase.name == "Embed #{name}" }.files.fetch(0)
    settings = item.settings
    item.settings = {}
    check.call("sign #{name} on copy")
    item.settings = settings
  end
  helper = project.targets.find { |target| target.name == "LidPilotHelper" }
  source = helper.source_build_phase.files.first
  helper.source_build_phase.files.delete(source)
  check.call("LidPilotHelper source set is stale")
  helper.source_build_phase.files << source
  helper_release = helper.build_configurations.find { |config| config.name == "Release" }
  helper_release.build_settings["ENABLE_HARDENED_RUNTIME"] = "NO"
  check.call("Release LidPilotHelper must enable hardened runtime")
  helper_release.build_settings["ENABLE_HARDENED_RUNTIME"] = "YES"
  release = app.build_configurations.find { |config| config.name == "Release" }
  release.build_settings["LIDPILOT_HELPER_IDENTIFIER"] = "com.lidpilot.app.dev.helper"
  check.call("Release app/helper identity settings disagree")

  log, result = generate.call
  raise "could not regenerate project: #{log}" unless result.success?
  log, result = generate.call("--check")
  raise "regenerated project was rejected: #{log}" unless result.success?
end
puts "project validation fixtures passed"
