#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"

# Run the real driver against a disposable checkout. No Git, Keychain,
# packaging, signing or notarization operation may escape this fixture.
Dir.mktmpdir("lidpilot-preflight-") do |root|
  bin = File.join(root, "bin")
  FileUtils.mkdir_p([bin, "#{root}/scripts", "#{root}/website", "#{root}/LidPilot.xcodeproj"])
  FileUtils.cp_r("Config", root)
  FileUtils.cp_r("website/updates", "#{root}/website")
  %w[release.sh validate_release_metadata.rb validate_pages_site.rb sparkle_feed.rb].each do |script|
    FileUtils.cp("scripts/#{script}", "#{root}/scripts")
  end
  File.write("#{root}/scripts/generate-project.rb", "exit 0\n")
  %w[git security xcodebuild xcrun hdiutil codesign lipo ditto sign_update generate_appcast].each do |tool|
    path = File.join(bin, tool)
    File.write(path, <<~'SH')
      #!/bin/bash
      case "${0##*/}" in
        git) [[ "$3" != status || -z "$FAIL_STATUS" ]] ;;
        security) echo "Developer ID Application Fixture" ;;
        *) echo "unexpected packaging tool" >&2; exit 97 ;;
      esac
    SH
    File.chmod(0o755, path)
  end
  env = {
    "PATH" => "#{bin}:/usr/bin:/bin", "TMPDIR" => root, "HOME" => root,
    "LIDPILOT_RELEASE_ROOT" => "#{root}/stages", "LIDPILOT_RELEASE_DERIVED_DATA" => "#{root}/derived",
    "LIDPILOT_PACKAGE_CACHE" => "#{root}/packages", "LIDPILOT_HARDWARE_APPROVED" => "1",
    "LIDPILOT_DEVELOPER_IDENTITY" => "Developer ID Application Fixture", "DEVELOPMENT_TEAM" => "TEST123456",
    "LIDPILOT_NOTARY_PROFILE" => "fixture", "SPARKLE_TOOLS_DIR" => bin, "SPARKLE_KEYCHAIN_ACCOUNT" => "fixture"
  }
  env["LIDPILOT_OPENSSL3"] = ENV["LIDPILOT_OPENSSL3"] if ENV.key?("LIDPILOT_OPENSSL3")
  check = lambda do |command, expected_error = nil, overrides = {}|
    output, status = Open3.capture2e(env.merge(overrides), "/bin/bash", "scripts/release.sh", command,
                                   chdir: root, unsetenv_others: true)
    passed = expected_error ? !status.success? && output.include?(expected_error) : status.success?
    raise "unexpected #{command} result (#{status.exitstatus}): #{output}" unless passed && !output.include?("unexpected packaging tool")
  end

  published = Integer(JSON.parse(File.read("website/updates/manifest.json")).fetch("build"))
  config = File.join(root, "Version.xcconfig")
  changelog = File.join(root, "CHANGELOG.md")
  File.write(config, "MARKETING_VERSION = 9.8.7\nCURRENT_PROJECT_VERSION = #{published + 1}\nARCHS = arm64\nMACOSX_DEPLOYMENT_TARGET = 15.0\n")
  File.write(changelog, "## [9.8.7] - Fixture\n\nRelease notes.\n")
  check.call("preflight")
  check.call("preflight", "could not read Git status", "FAIL_STATUS" => "1")
  File.write(changelog, "## 9x8x7\n\nWrong release.\n")
  check.call("preflight", "no release-notes section")
  File.write(changelog, "## 9.8.7\n\nRelease notes.\n")
  stage = "#{root}/stages/9.8.7-#{published + 1}"
  FileUtils.mkdir_p(["#{stage}/export/LidPilot.app", "#{stage}/dmg-root", "#{stage}/update"])
  check.call("archive", "refusing to overwrite")
  check.call("dmg", "refusing to overwrite")
  check.call("sign-update", "refusing to overwrite")
  File.write(config, File.read(config).sub("CURRENT_PROJECT_VERSION = #{published + 1}", "CURRENT_PROJECT_VERSION = #{published}"))
  check.call("preflight", "not greater than the signed stable build #{published}")
end
puts "release preflight fixtures passed"
