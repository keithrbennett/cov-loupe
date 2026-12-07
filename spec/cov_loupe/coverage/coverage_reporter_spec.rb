# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CovLoupe::CoverageReporter do
  let(:model) { instance_double(CovLoupe::CoverageModel) }
  # Data is pre-sorted by percentage ascending (as model.list returns)
  let(:files_data) do
    [
      { 'file' => 'lib/zero.rb',   'percentage' =>  0.0, 'covered' =>  0, 'total' => 10,
        'stale' => 'deleted' },
      { 'file' => 'lib/low.rb',    'percentage' => 25.0, 'covered' =>  5, 'total' => 20,
        'stale' => 'ok' },
      { 'file' => 'lib/empty.rb',  'percentage' => nil,  'covered' =>  0, 'total' =>  0,
        'stale' => 'ok' },
      { 'file' => 'lib/medium.rb', 'percentage' => 60.0, 'covered' => 12, 'total' => 20,
        'stale' => 'ok' },
      { 'file' => 'lib/high.rb',   'percentage' => 95.0, 'covered' => 19, 'total' => 20,
        'stale' => 'ok' },
    ]
  end

  before do
    allow(model).to receive(:list).with(sort_order: :ascending).and_return({
      'files'                 => files_data,
      'skipped_files'         => [],
      'not_in_coverage_files' => [],
      'newer_files'           => [],
      'deleted_files'         => [],
    })
  end

  describe '.report' do
    it 'returns formatted low coverage files string' do
      result = described_class.report(threshold: 80, count: 5, model: model)

      expect(result).to be_a(String)
      expect(result).to include('Lowest coverage files (< 80%):')
      expect(result).to include('lib/zero.rb')
    end

    it 'includes files below threshold sorted by coverage ascending' do
      result = described_class.report(threshold: 80, count: 5, model: model)

      expect(result).to include('lib/zero.rb', 'lib/low.rb', 'lib/medium.rb')
      expect(result).not_to include('lib/empty.rb')
      expect(result).not_to include('lib/high.rb')
    end

    it 'respects count parameter' do
      result = described_class.report(threshold: 80, count: 2, model: model)

      expect(result).to include('lib/zero.rb')
      expect(result).to include('lib/low.rb')
      expect(result).not_to include('lib/medium.rb')
    end

    it 'returns nil when no files below threshold' do
      result = described_class.report(threshold: 0, count: 5, model: model)

      expect(result).to be_nil
    end

    it 'uses threshold in header' do
      result = described_class.report(threshold: 90, count: 5, model: model)

      expect(result).to include('< 90%')
    end

    it 'uses default threshold of 80' do
      result = described_class.report(count: 5, model: model)

      expect(result).to include('< 80%')
      expect(result).not_to include('lib/high.rb')
    end

    it 'uses default count of 5' do
      result = described_class.report(threshold: 100, model: model)

      # All 4 files are below 100%
      expect(result).to include('lib/zero.rb')
      expect(result).to include('lib/high.rb')
    end

    it 'aligns percentages correctly' do
      result = described_class.report(threshold: 100, count: 5, model: model)
      lines = result.split("\n")

      # lines[0] is empty (leading newline), lines[1] is header, lines[2..] are data
      expect(lines[2]).to match(/^\s+0\.00%/)
      expect(lines[3]).to match(/^\s+25\.00%/)
    end

    it 'does not display incomplete coverage as 100%' do
      files_data.replace([{ 'file' => 'lib/almost.rb', 'percentage' => 99.95, 'stale' => 'ok' }])
      result = described_class.report(threshold: 100, count: 5, model: model)

      expect(result).to include(' 99.95%  lib/almost.rb')
      expect(result).not_to include('100.0')
    end

    it 'marks stale files in the output' do
      result = described_class.report(threshold: 80, count: 5, model: model)

      expect(result).to include('lib/zero.rb (stale: deleted)')
      expect(result).not_to include('lib/low.rb (stale: ok)')
    end
  end

  describe 'module_function behavior' do
    it 'report is available as a module method' do
      expect(described_class).to respond_to(:report)
    end

    it 'report is available as a private instance method when included' do
      klass = Class.new { include CovLoupe::CoverageReporter }
      expect(klass.private_instance_methods).to include(:report)
    end
  end

  describe 'with custom coverage_file path' do
    let(:custom_root) { File.expand_path('spec/fixtures/project_custom_coverage') }
    let(:custom_coverage_file) { File.join(custom_root, 'custom_coverage/coverage.json') }

    it 'uses custom coverage_file path when provided' do
      result = described_class.report(
        threshold:     80,
        count:         5,
        root:          custom_root,
        coverage_file: custom_coverage_file
      )

      expect(result).to be_a(String)
      expect(result).to include('Lowest coverage files (< 80%):')
      expect(result).to include('lib/bar.rb')  # 25% coverage
      expect(result).to include('lib/foo.rb')  # ~66.7% coverage
      expect(result).not_to include('stale')
    end

    it 'keeps all fixture files fresh' do
      model = CovLoupe::CoverageModel.new(root: custom_root, coverage_file: custom_coverage_file)
      expect(model.list['files'].map { |f| f['stale'] }).to all(eq('ok'))
    end

    it 'uses custom coverage_file path without root' do
      # When root is not specified, it should use the directory containing the coverage_file
      Dir.chdir(custom_root) do
        result = described_class.report(
          threshold:     80,
          count:         5,
          coverage_file: 'custom_coverage/coverage.json'
        )

        expect(result).to be_a(String)
        expect(result).to include('Lowest coverage files (< 80%):')
        expect(result).to include('lib/bar.rb')
      end
    end
  end

  describe 'with SimpleCov defaults' do
    let(:custom_root) { File.expand_path('spec/fixtures/project_custom_coverage') }

    [
      ['a relative coverage_dir', 'custom_coverage'],
      ['an absolute coverage_dir', File.expand_path('spec/fixtures/project_custom_coverage/custom_coverage')],
    ].each do |description, coverage_dir|
      it "finds coverage.json under #{description}" do
        stub_const('SimpleCov', Module.new)
        allow(SimpleCov).to receive_messages(root: custom_root, coverage_dir: coverage_dir)

        expect(described_class.report(threshold: 80, count: 5)).to include('lib/bar.rb')
      end
    end

    it 'looks for coverage_dir under an explicit root rather than SimpleCov.root' do
      stub_const('SimpleCov', Module.new)
      allow(SimpleCov).to receive_messages(root: File.expand_path('spec/fixtures/project1'),
        coverage_dir: 'custom_coverage')

      expect(described_class.report(threshold: 80, count: 5, root: custom_root)).to include('lib/bar.rb')
    end
  end
end
