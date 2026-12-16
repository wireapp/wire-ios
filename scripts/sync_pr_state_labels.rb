#!/usr/bin/env ruby
# frozen_string_literal: true

require 'json'
require 'open3'

# Only these labels are managed; all other labels are preserved.
module PRStateLabels
  LABELS = ['WIP', 'Ready for Review', 'Ready for QA'].freeze

  def self.desired(pr)
    return 'WIP' if pr.fetch('isDraft')

    reviews = {}
    pr.fetch('reviews').each do |review|
      next unless %w[APPROVED CHANGES_REQUESTED DISMISSED].include?(review['state'])
      login = review.dig('author', 'login')
      next unless login && login != pr.dig('author', 'login')

      reviews[login] = review['state']
    end
    return 'Ready for QA' if reviews.values.count('APPROVED') >= 2

    checks = pr.fetch('statusCheckRollup')
    results = checks.map do |check|
      check['__typename'] == 'CheckRun' ?
        (check['status'] == 'COMPLETED' ? check['conclusion'] : 'PENDING') : check['state']
    end
    green = results.include?('SUCCESS') && (results - %w[SUCCESS SKIPPED NEUTRAL]).empty?
    reviewers = pr.fetch('reviewRequests').select { |r| r['__typename'] == 'User' }
    'Ready for Review' if green && reviewers.map { |r| r.fetch('login') }.uniq.size >= 2
  end

  def self.gh(*args)
    output, error, status = Open3.capture3('gh', *args)
    raise "gh #{args.first}: #{error}" unless status.success?

    output
  end

  def self.automated_reviews_resolved?(repo, number)
    owner, name = repo.split('/')
    query = <<~GRAPHQL
      query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
        repository(owner: $owner, name: $name) {
          pullRequest(number: $number) {
            reviewThreads(first: 100, after: $endCursor) {
              nodes {
                isResolved
                comments(first: 1) { nodes { author { login } } }
              }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
      }
    GRAPHQL
    pages = JSON.parse(gh('api', 'graphql', '--paginate', '--slurp',
                          '-f', "query=#{query}", '-f', "owner=#{owner}",
                          '-f', "name=#{name}", '-F', "number=#{number}"))
    pages.all? do |page|
      threads = page.fetch('data').fetch('repository').fetch('pullRequest').fetch('reviewThreads').fetch('nodes')
      threads.all? do |thread|
        # A reply or an outdated diff does not resolve a review thread.
        login = thread.fetch('comments').fetch('nodes').first&.dig('author', 'login').to_s.downcase
        automated = %w[
          copilot copilot-pull-request-reviewer copilot-pull-request-reviewer[bot]
          semgrep-code-wireapp semgrep-code-wireapp[bot]
        ].include?(login)
        !automated || thread.fetch('isResolved')
      end
    end
  end

  def self.sync(repo)
    pages = JSON.parse(gh('api', '--paginate', '--slurp', "repos/#{repo}/pulls?state=open&per_page=100"))
    pages.flatten.each do |pull|
      number = pull.fetch('number').to_s
      fields = 'state,author,isDraft,reviews,reviewRequests,statusCheckRollup,labels'
      pr = JSON.parse(gh('pr', 'view', number, '--repo', repo, '--json', fields))
      next unless pr.fetch('state') == 'OPEN'

      desired = desired(pr)
      desired = nil if desired == 'Ready for Review' && !automated_reviews_resolved?(repo, number)
      current = pr.fetch('labels').map { |label| label.fetch('name') }
      remove = current.select do |label|
        LABELS.any? { |managed| managed.casecmp(label).zero? } && !label.casecmp(desired.to_s).zero?
      end
      add = desired && current.none? { |label| label.casecmp(desired).zero? }
      next unless add || !remove.empty?

      args = ['pr', 'edit', number, '--repo', repo]
      args += ['--add-label', desired] if add
      remove.each { |label| args += ['--remove-label', label] }
      gh(*args)
      puts "##{number}: #{desired || 'no state label'}"
    end
  end
end

PRStateLabels.sync(ENV.fetch('GITHUB_REPOSITORY')) if $PROGRAM_NAME == __FILE__
