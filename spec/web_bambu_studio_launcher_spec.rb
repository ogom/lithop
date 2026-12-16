# frozen_string_literal: true

require "tempfile"
require "lithop"
require "lithop/web/bambu_studio_launcher"

RSpec.describe Lithop::Web::BambuStudioLauncher do
  it "opens a Bambu project copy with the recorded palette and leaves the selected artifact intact" do
    Dir.mktmpdir do |directory|
      model = File.join(directory, "lithop 日本語.3mf")
      colors = %w[#0086D6 #EC008C #F4EE2A #FFFFFF #000000]
      body = "<resources>#{" " * 32_768}</resources>"
      header = '<metadata name="Application">Lithop 0.4.0</metadata>'
      Zip::OutputStream.open(model) do |archive|
        archive.put_next_entry("3D/3dmodel.model")
        archive.write(header + body)
        archive.put_next_entry("Metadata/project_settings.config")
        archive.write(JSON.generate("filament_colour" => colors, "layer_height" => "0.08"))
        archive.put_next_entry("Metadata/model_settings.config")
        archive.write('<metadata key="extruder" value="5"/>')
      end
      original = File.binread(model)
      runner = spy("runner", call: true)
      launcher = described_class.new(platform: "arm64-darwin", runner:)

      expect(launcher.open(job_id: "job-1", path: model)).to be(true)

      copy = File.join(directory, ".bambu-studio", File.basename(model))
      expect(runner).to have_received(:call).with(["/usr/bin/open", "-b", "com.bambulab.bambu-studio", copy], 5)
      expect(File.binread(model)).to eq(original)
      Zip::File.open(copy) do |archive|
        expect(archive.read("3D/3dmodel.model")).to include(
          '<metadata name="Application">BambuStudio-', 'name="lithop:Application" preserve="1">Lithop 0.4.0', body
        )
        expect(archive.read("Metadata/model_settings.config")).to eq('<metadata key="extruder" value="5"/>')
        project = JSON.parse(archive.read("Metadata/project_settings.config"))
        expect(project).to include(
          "filament_colour" => colors, "layer_height" => "0.08", "filament_self_index" => %w[1 2 3 4 5]
        )
      end
    end
  end

  it "rejects unsupported platforms and non-3MF files before launching" do
    model = Tempfile.new(["lithop", ".stl"])
    runner = spy("runner")

    expect do
      described_class.new(platform: "linux", runner:).open(job_id: "job-1", path: model.path)
    end.to raise_error(described_class::UnsupportedPlatformError)
    expect do
      described_class.new(platform: "darwin", runner:).open(job_id: "job-1", path: model.path)
    end.to raise_error(described_class::InvalidArtifactError, "artifact must be a 3MF file")
    expect(runner).not_to have_received(:call)
  ensure
    model&.close!
  end

  it "prevents a second launch while the first request is active" do
    model = Tempfile.new(["lithop", ".3mf"])
    Zip::OutputStream.open(model.path) do |archive|
      archive.put_next_entry("3D/3dmodel.model")
      archive.write("<model/>")
    end
    started = Queue.new
    release = Queue.new
    runner = lambda do |_command, _timeout|
      started << true
      release.pop
      true
    end
    launcher = described_class.new(platform: "darwin", runner:)
    first = Thread.new { launcher.open(job_id: "job-1", path: model.path) }
    started.pop

    expect(launcher).to be_active("job-1")
    expect { launcher.open(job_id: "job-2", path: model.path) }.to raise_error(described_class::BusyError)

    release << true
    expect(first.value).to be(true)
    expect(launcher).not_to be_active("job-1")
  ensure
    release << true if release && release.empty?
    first&.join
    model&.close!
  end
end
