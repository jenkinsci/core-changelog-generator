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

  def test_co_authors_are_resolved_once_from_trailers_only
    message = <<~MESSAGE
      Subject

      Co-authored-by: Ignored <body@example.org>
      This paragraph is not a trailer.

      Co-Authored-By: Alex Example <alex+dev@example.org>
      Co-authored-by: Alex Example <alex+dev@example.org>
      Co-authored-by: Unlinked User <unknown@example.org>
    MESSAGE
    commits = [{ 'author' => { 'login' => 'primary' }, 'commit' => { 'message' => message } }]
    change = generate_change('No proposed entry', commits)

    assert_equal ['primary', 'alex', 'Unlinked User (unknown@example.org)'], change.fetch('authors')
  end

  private

  def generate_message(body)
    generate_change(body, []).fetch('message')
  end

  def generate_change(body, commits)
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
          *'q=alex%2Bdev%40example.org+in%3Aemail') echo '{"items":[{"login":"alex"}]}' ;;
          *'q=unknown%40example.org+in%3Aemail') echo '{"items":[]}' ;;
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
