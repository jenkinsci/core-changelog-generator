require 'date'
require 'json'
require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'yaml'

class GenerateJenkinsChangelogTest < Minitest::Test
  GENERATOR = File.expand_path('../generate-jenkins-changelog.rb', __dir__)
  CONFIG = File.expand_path('../changelog-config.yml', __dir__)

  def test_only_leading_bullet_markers_are_removed
    body = <<~MARKDOWN
      ### Proposed changelog entries
      <!-- This placeholder should not appear. -->
      - The `stop-builds` command now works.
        - Limit the SECURITY-3657 fix to the controller JVM.

      -verbose and `--dry-run` are command-line flags.
      ### Testing done
      This section is not part of the changelog.
    MARKDOWN
    expected = <<~MESSAGE
      TODO fixup changelog
      The <code>stop-builds</code> command now works.
      Limit the SECURITY-3657 fix to the controller JVM.

      -verbose and <code>--dry-run</code> are command-line flags.
    MESSAGE

    assert_equal expected.chomp, generate_message(body.gsub("\n", "\r\n"))
  end

  def test_empty_bullet_uses_the_existing_fallback
    body = "### Proposed changelog entries\n- <!-- Fill in this entry. -->\n"

    assert_equal "TODO fixup changelog\n(No proposed changelog)", generate_message(body)
  end

  def test_preserves_the_certificate_year_range
    entry = "Add a new Jenkins project root certificate as a trust anchor for update sites (2026-2036) in preparation for the current one's expiration in 2028."
    body = "### Proposed changelog entries\n- #{entry}\n"

    assert_equal "TODO fixup changelog\n#{entry}", generate_message(body)
  end

  def test_merge_commit_authors_are_ignored
    commits = [
      { 'author' => { 'login' => 'contributor' }, 'parents' => [{ 'sha' => 'a' }] },
      { 'author' => { 'login' => 'maintainer' },
        'parents' => [{ 'sha' => 'b' }, { 'sha' => 'c' }] }
    ]
    entry = generate_entry("### Proposed changelog entries\n- Fix example.\n", commits)

    assert_equal ['contributor'], entry.fetch('authors')
  end

  private

  def generate_message(body)
    generate_entry(body).fetch('message')
  end

  def generate_entry(body, commits = [])
    Dir.mktmpdir do |directory|
      git(directory, 'init', '--quiet', '--object-format=sha1')
      git(directory, 'commit', '--quiet', '--allow-empty', '-m', 'Previous release')
      git(directory, 'tag', 'jenkins-2.580.2')
      git(directory, 'commit', '--quiet', '--allow-empty', '-m', 'Fix changelog example (#12345)')
      git(directory, 'tag', 'jenkins-2.580.3')
      File.write(File.join(directory, 'licenseCompleter.groovy'), '')
      File.write(File.join(directory, 'pull.json'), JSON.generate(
        'title' => 'Fix changelog example', 'body' => body, 'labels' => [{ 'name' => 'bug' }]
      ))
      File.write(File.join(directory, 'commits.json'), JSON.generate(commits))
      curl = File.join(directory, 'curl')
      File.write(curl, <<~SH)
        #!/bin/sh
        case "$*" in
          *'/pulls/12345/commits') cat commits.json ;;
          *'/pulls/12345') cat pull.json ;;
          *) exit 1 ;;
        esac
      SH
      File.chmod(0o755, curl)
      env = {
        'PATH' => [directory, ENV.fetch('PATH')].join(File::PATH_SEPARATOR),
        'CONFIG_PATH' => CONFIG,
        'GITHUB_AUTH' => ':',
        'CHANGELOG_YAML_PATH' => nil,
        'CHANGELOG_MD_PATH' => nil
      }
      output, error, status = Open3.capture3(env, RbConfig.ruby, GENERATOR, '2.580.3', chdir: directory)
      assert status.success?, error
      YAML.safe_load(output, permitted_classes: [Date]).first.fetch('changes').first
    end
  end

  def git(directory, *args)
    output, status = Open3.capture2e('git', '-c', 'commit.gpgSign=false', '-c', 'tag.gpgSign=false',
                                    '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                                    *args, chdir: directory)
    assert status.success?, output
  end
end
