# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require 'json'
require 'cov_loupe/tools/project_coverage_tool'
require 'cov_loupe/tools/project_coverage_totals_tool'
require 'cov_loupe/tools/file_coverage_summary_tool'
require 'cov_loupe/tools/file_coverage_raw_tool'
require 'cov_loupe/tools/file_coverage_detailed_tool'
require 'cov_loupe/tools/file_uncovered_lines_tool'

RSpec.describe 'Trailing newline staleness handling' do
  let(:tmpdir) { Dir.mktmpdir }
  let(:coverage_path) { File.join(tmpdir, 'coverage', 'coverage.json') }
  let(:server_context) { null_server_context }

  let(:with_newline_path) { File.join(tmpdir, 'lib', 'with_newline.rb') }
  let(:no_newline_path) { File.join(tmpdir, 'lib', 'no_newline.rb') }
  let(:crlf_no_newline_path) { File.join(tmpdir, 'lib', 'crlf_no_newline.rb') }
  let(:single_line_path) { File.join(tmpdir, 'lib', 'single_line.rb') }

  let(:coverage_map) do
    {
      with_newline_path    => { 'lines' => [1, 0, nil] },
      no_newline_path      => { 'lines' => [1, 1, nil] },
      crlf_no_newline_path => { 'lines' => [1, 0] },
      single_line_path     => { 'lines' => [1] },
    }
  end

  before do
    FileUtils.mkdir_p(File.join(tmpdir, 'lib'))
    FileUtils.mkdir_p(File.dirname(coverage_path))

    File.binwrite(with_newline_path, "def a\n  1\nend\n")
    File.binwrite(no_newline_path, "def b\n  2\nend")
    File.binwrite(crlf_no_newline_path, "a = 1\r\nb = 2")
    File.binwrite(single_line_path, 'x = 1')

    # Coverage timestamp newer than all source files
    future_ts = Time.now.to_i + 60
    doc = coverage_json_document(coverage: coverage_map, timestamp: future_ts)
    File.write(coverage_path, JSON.generate(doc))
  end

  after do
    FileUtils.rm_rf(tmpdir)
  end

  describe 'MCP tools' do
    it 'reports ok staleness and includes files without trailing newlines in project_coverage' do
      response = CovLoupe::Tools::ProjectCoverageTool.call(
        root:           tmpdir,
        coverage_file:  coverage_path,
        format:         'json',
        raise_on_stale: true,
        server_context: server_context
      )
      expect(response).not_to be_error

      data = response_json(response)
      expect(data['length_mismatch_files']).to eq([])
      expect(data['files'].map { |f| f['stale'] }).to all(eq('ok'))
      expect(data['files'].length).to eq(4)
    end

    it 'includes files without trailing newlines in project_coverage_totals' do
      response = CovLoupe::Tools::ProjectCoverageTotalsTool.call(
        root:           tmpdir,
        coverage_file:  coverage_path,
        raise_on_stale: true,
        server_context: server_context
      )
      expect(response).not_to be_error

      data = response_json(response)
      expect(data['file_counts']['total']).to eq(4)
      expect(data['file_counts']['with_coverage']['ok']).to eq(4)
      expect(data['file_counts']['with_coverage']['stale']['by_type']['length_mismatch']).to eq(0)
      expect(data['covered']).to eq(5)
      expect(data['uncovered']).to eq(2)
      expect(data['total']).to eq(7)
    end

    [
      CovLoupe::Tools::FileCoverageSummaryTool,
      CovLoupe::Tools::FileCoverageRawTool,
      CovLoupe::Tools::FileCoverageDetailedTool,
      CovLoupe::Tools::FileUncoveredLinesTool,
    ].each do |tool_class|
      it "reports stale: 'ok' in #{tool_class.name.split('::').last} for file without trailing newline" do
        response = tool_class.call(
          path:           'lib/no_newline.rb',
          root:           tmpdir,
          coverage_file:  coverage_path,
          raise_on_stale: true,
          server_context: server_context
        )
        expect(response).not_to be_error

        data = response_json(response)
        expect(data['stale']).to eq('ok')
      end
    end

    it 'still flags genuine line-count mismatch as length_mismatch and excludes it from totals' do
      File.binwrite(no_newline_path, "def b\n  2\n  3\nend")

      list_resp = CovLoupe::Tools::ProjectCoverageTool.call(
        root:           tmpdir,
        coverage_file:  coverage_path,
        format:         'json',
        server_context: server_context
      )
      expect(list_resp).not_to be_error
      list_data = response_json(list_resp)
      expect(list_data['length_mismatch_files']).to eq(['lib/no_newline.rb'])
      no_nl_row = list_data['files'].find { |f| f['file'] == 'lib/no_newline.rb' }
      expect(no_nl_row['stale']).to eq('length_mismatch')

      totals_resp = CovLoupe::Tools::ProjectCoverageTotalsTool.call(
        root:           tmpdir,
        coverage_file:  coverage_path,
        server_context: server_context
      )
      expect(totals_resp).not_to be_error
      totals_data = response_json(totals_resp)
      expect(totals_data['file_counts']['with_coverage']['ok']).to eq(3)
      expect(totals_data['file_counts']['with_coverage']['stale']['by_type']['length_mismatch']).to eq(1)
      expect(totals_data['covered']).to eq(3)
      expect(totals_data['uncovered']).to eq(2)
      expect(totals_data['total']).to eq(5)
    end
  end

  describe 'CLI commands' do
    def run_cli_json(*args)
      out, _err, status = run_cli_with_status(
        '-R', tmpdir, '-c', coverage_path, '-f', 'json', *args
      )
      expect(status).to eq(0)
      JSON.parse(out)
    end

    it 'reports ok staleness across list and totals commands with --raise-on-stale=true' do
      list_data = run_cli_json('list', '--raise-on-stale=true')
      expect(list_data['length_mismatch_files']).to eq([])
      expect(list_data['files'].map { |f| f['stale'] }).to all(eq('ok'))

      totals_data = run_cli_json('totals', '--raise-on-stale=true')
      expect(totals_data['file_counts']['with_coverage']['ok']).to eq(4)
      expect(totals_data['file_counts']['with_coverage']['stale']['by_type']['length_mismatch']).to eq(0)
    end

    %w[summary raw detailed uncovered].each do |subcommand|
      it "reports stale: 'ok' in CLI #{subcommand} with --raise-on-stale=true" do
        data = run_cli_json(subcommand, 'lib/no_newline.rb', '--raise-on-stale=true')
        expect(data['stale']).to eq('ok')
      end
    end

    it 'fails with --raise-on-stale=true on a genuine line-count mismatch without trailing newline' do
      File.binwrite(no_newline_path, "def b\n  2\n  3\nend")

      _out, err, status = run_cli_with_status(
        '-R', tmpdir, '-c', coverage_path, 'summary', 'lib/no_newline.rb', '--raise-on-stale=true'
      )
      expect(status).to eq(1)
      expect(err).to match(/stale/i)
    end
  end
end
