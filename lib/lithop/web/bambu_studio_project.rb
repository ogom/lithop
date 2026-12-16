# frozen_string_literal: true

require "json"
require "tempfile"
require "zip"

module Lithop
  module Web
    # Prepares a project copy so Bambu Studio loads the job's palette with its meshes.
    class BambuStudioProject
      HEADER_SIZE = 16_384
      MODEL = ThreeMFModelWriter::MODEL_PATH
      SETTINGS = ThreeMFBambuMetadata::PROJECT_SETTINGS_PATH
      APPLICATION = %r{<metadata name="Application">(Lithop [^<]+)</metadata>}
      LITHOP_APPLICATION = '<metadata name="lithop:Application" preserve="1">Lithop '

      def initialize(path)
        @path = path
      end

      def prepare
        Zip::File.open(@path) do |archive|
          return @path unless archive.find_entry(SETTINGS)

          header = archive.get_input_stream(MODEL) { |input| input.read(HEADER_SIZE).to_s }
          return @path unless APPLICATION.match?(header) || header.include?(LITHOP_APPLICATION)

          settings = JSON.parse(archive.read(SETTINGS))
          project_settings = with_project_defaults(settings)
          project_header = header.sub(APPLICATION) do
            source = Regexp.last_match(1)
            %(<metadata name="Application">#{ThreeMFModelWriter::BAMBU_STUDIO_APPLICATION}</metadata>\n) +
              %(  <metadata name="lithop:Application" preserve="1">#{source}</metadata>)
          end
          return @path if project_header == header && project_settings == settings

          write_copy(archive, project_header, project_settings)
        end
      rescue Zip::Error, JSON::ParserError, SystemCallError => e
        raise InputError, "could not prepare Bambu Studio project: #{e.message}"
      end

      private

      def with_project_defaults(settings)
        colors = settings["filament_colour"] if settings.is_a?(Hash)
        raise InputError, "3MF is missing its filament colors" unless colors.is_a?(Array) && !colors.empty?

        diameter = FilamentProfile.default.materials.first.diameter_mm.to_s
        ThreeMFBambuMetadata.project_defaults(Array.new(colors.length, diameter)).merge(settings)
      end

      def write_copy(archive, header, settings)
        directory = File.join(File.dirname(@path), ".bambu-studio")
        begin
          Dir.mkdir(directory, 0o700)
        rescue Errno::EEXIST
          raise InputError, "invalid Bambu Studio project directory" unless File.lstat(directory).directory?
        end
        destination = File.join(directory, File.basename(@path))
        Tempfile.create("project-", directory, binmode: true) do |temporary|
          Zip::OutputStream.open(temporary.path, suppress_extra_fields: true) do |output|
            archive.each { |entry| copy_entry(archive, entry, output, header, settings) }
          end
          File.rename(temporary.path, destination)
        end
        destination
      end

      def copy_entry(archive, entry, output, header, settings)
        output.put_next_entry(entry.name, "", Zip::ExtraField.new, Zip::Entry::DEFLATED, Zlib::BEST_SPEED)
        if entry.name == SETTINGS
          output.write(JSON.pretty_generate(settings) << "\n")
          return
        end

        archive.get_input_stream(entry) do |input|
          if entry.name == MODEL
            input.read(HEADER_SIZE)
            output.write(header)
          end
          IO.copy_stream(input, output)
        end
      end
    end
  end
end
