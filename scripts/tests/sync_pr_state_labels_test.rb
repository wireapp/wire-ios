require 'minitest/autorun'
require_relative '../sync_pr_state_labels'

class PRStateLabelsTest < Minitest::Test
  def setup
    @pr = {
      'isDraft' => false, 'author' => { 'login' => 'author' }, 'reviews' => [],
      'reviewRequests' => %w[alice bob].map { |login| { '__typename' => 'User', 'login' => login } },
      'statusCheckRollup' => [{ '__typename' => 'StatusContext', 'state' => 'SUCCESS' }]
    }
  end

  def review(login, state)
    { 'author' => { 'login' => login }, 'state' => state }
  end

  def thread_page(login, resolved)
    { 'data' => { 'repository' => { 'pullRequest' => { 'reviewThreads' => { 'nodes' => [
      { 'isResolved' => resolved, 'isOutdated' => true,
        'comments' => { 'nodes' => [{ 'author' => { 'login' => login } }] } }
    ] } } } } }
  end

  def test_automated_review_threads_must_be_resolved_on_every_page
    pages = [thread_page('human', false), thread_page('copilot-pull-request-reviewer', false)]
    PRStateLabels.stub(:gh, JSON.generate(pages)) do
      refute PRStateLabels.automated_reviews_resolved?('wireapp/wire-ios', '42')
    end
    %w[Copilot copilot-pull-request-reviewer copilot-pull-request-reviewer[bot] semgrep-code-wireapp semgrep-code-wireapp[bot]].each do |login|
      PRStateLabels.stub(:gh, JSON.generate([thread_page(login, false)])) do
        refute PRStateLabels.automated_reviews_resolved?('wireapp/wire-ios', '42')
      end
      PRStateLabels.stub(:gh, JSON.generate([thread_page('human', false), thread_page(login, true)])) do
        assert PRStateLabels.automated_reviews_resolved?('wireapp/wire-ios', '42')
      end
    end
  end

  def test_draft_overrides_approvals
    @pr['isDraft'] = true
    @pr['reviews'] = %w[alice bob].map { |login| review(login, 'APPROVED') }
    assert_equal 'WIP', PRStateLabels.desired(@pr)
  end

  def test_sync_removes_ready_for_review_until_semgrep_threads_are_resolved
    @pr.merge!('state' => 'OPEN', 'labels' => [{ 'name' => 'Ready for Review' }])
    [false, true].each do |resolved|
      calls = []
      response = lambda do |*args|
        calls << args
        case args[0..1]
        when ['api', '--paginate'] then JSON.generate([[{ 'number' => 42 }]])
        when ['pr', 'view'] then JSON.generate(@pr)
        when ['api', 'graphql']
          JSON.generate([thread_page('human', false), thread_page('semgrep-code-wireapp[bot]', resolved)])
        else ''
        end
      end
      PRStateLabels.stub(:gh, response) { PRStateLabels.sync('wireapp/wire-ios') }
      edits = calls.select { |args| args[0..1] == ['pr', 'edit'] }
      if resolved
        assert_empty edits
      else
        assert_equal [['pr', 'edit', '42', '--repo', 'wireapp/wire-ios',
                       '--remove-label', 'Ready for Review']], edits
      end
    end
  end

  def test_sync_preserves_other_labels
    @pr.merge!('state' => 'OPEN', 'isDraft' => true,
               'labels' => [{ 'name' => 'Discipline' }, { 'name' => 'Ready for Review' }])
    calls = []
    response = lambda do |*args|
      calls << args
      case args[0..1]
      when ['api', '--paginate'] then JSON.generate([[{ 'number' => 42 }]])
      when ['pr', 'view'] then JSON.generate(@pr)
      else ''
      end
    end
    PRStateLabels.stub(:gh, response) { PRStateLabels.sync('wireapp/wire-ios') }
    assert_equal ['pr', 'edit', '42', '--repo', 'wireapp/wire-ios',
                  '--add-label', 'WIP', '--remove-label', 'Ready for Review'], calls.last
  end

  def test_green_checks_and_two_requested_users
    assert_equal 'Ready for Review', PRStateLabels.desired(@pr)
    @pr['reviewRequests'][1]['__typename'] = 'Team'
    assert_nil PRStateLabels.desired(@pr)
  end

  def test_checks_must_have_a_success_and_no_unfinished_or_failed_checks
    @pr['statusCheckRollup'] = []
    assert_nil PRStateLabels.desired(@pr)
    %w[FAILURE CANCELLED TIMED_OUT ACTION_REQUIRED SKIPPED NEUTRAL].each do |result|
      @pr['statusCheckRollup'] = [{ '__typename' => 'CheckRun', 'status' => 'COMPLETED', 'conclusion' => result }]
      assert_nil PRStateLabels.desired(@pr), result
    end
    @pr['statusCheckRollup'] = [{ '__typename' => 'CheckRun', 'status' => 'IN_PROGRESS', 'conclusion' => 'SUCCESS' }]
    assert_nil PRStateLabels.desired(@pr)
  end

  def test_skipped_checks_are_allowed_alongside_success
    @pr['statusCheckRollup'] << { '__typename' => 'CheckRun', 'status' => 'COMPLETED', 'conclusion' => 'SKIPPED' }
    assert_equal 'Ready for Review', PRStateLabels.desired(@pr)
    @pr['statusCheckRollup'] << { '__typename' => 'StatusContext', 'state' => 'PENDING' }
    assert_nil PRStateLabels.desired(@pr)
  end

  def test_two_distinct_approvals_override_review_requests_and_checks
    @pr['reviewRequests'] = []
    @pr['statusCheckRollup'] = []
    @pr['reviews'] = [review('alice', 'APPROVED'), review('alice', 'APPROVED')]
    assert_nil PRStateLabels.desired(@pr)
    @pr['reviews'] << review('bob', 'APPROVED')
    @pr['reviews'] << review('alice', 'COMMENTED')
    assert_equal 'Ready for QA', PRStateLabels.desired(@pr)
    @pr['reviews'] << review('bob', 'DISMISSED')
    assert_nil PRStateLabels.desired(@pr)
    @pr['reviews'] << review('bob', 'APPROVED')
    @pr['reviews'] << review('alice', 'CHANGES_REQUESTED')
    assert_nil PRStateLabels.desired(@pr)
  end
end
