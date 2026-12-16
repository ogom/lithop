# frozen_string_literal: true

module Lithop
  # Sweeps a fixed-width frame profile around the panel in millimeters.
  class Frame
    # Ten-degree steps around each quarter circle, including both endpoints.
    ARC = (0..90).step(10).map do |degrees|
      angle = degrees * Math::PI / 180
      [Math.cos(angle).round(12), Math.sin(angle).round(12)]
    end.freeze

    def self.add_to(plan, settings)
      triangles = new(settings).triangles
      first_region = plan.parts.first.region
      frame = ThreeMF::Part.new(material: :white, name: "frame", region: first_region, triangles:)
      first_plate, other_plates = plan.parts.partition { |part| part.region == first_region }
      counts = plan.triangle_counts_by_material.dup
      counts[:white] += triangles.size
      MaterialMeshPlan::Result.new(parts: [*first_plate, frame, *other_plates],
                                   triangle_count: counts.values.sum, triangle_counts_by_material: counts.freeze)
    end

    def initialize(settings)
      @width = settings.width
      @height = settings.height
      @border = settings.frame_width
      @thickness = settings.frame_thickness
    end

    def triangles
      rings = profile
      triangles = []
      rings.each_with_index do |ring, index|
        previous = rings[index - 1]
        ring.each_index do |i|
          a = previous[i - 1]
          b = previous[i]
          c = ring[i]
          d = ring[i - 1]
          # Each outer corner converges to a single point on the flat top and bottom.
          triangles << [a, b, c] unless a == b
          triangles << [a, c, d] unless c == d
        end
      end
      triangles
    end

    private

    # Follow the section from the inner bottom edge, around the outside, then
    # across the top bevel. The original 2 x 2.5 mm section has 0.2 mm fillets.
    def profile
      edge = @border * 0.1
      rise = @thickness * 0.08
      # Keep the rounded corners apart even for very small panels.
      inner_radius = [edge, 0.2, @width / 4.0, @height / 4.0].min
      rings = ARC.map do |cos, sin|
        offset = edge * (1 - cos)
        ring(offset, inner_radius + offset, rise * (1 - sin))
      end
      ARC.reverse_each do |cos, sin|
        ring_radius = edge * cos
        rings << ring(@border - edge + ring_radius, ring_radius, rise * (1 - sin))
      end
      ARC.each do |cos, sin|
        ring_radius = edge * cos
        rings << ring(@border - edge + ring_radius, ring_radius, @thickness - (rise * (1 - sin)))
      end
      bevel = @border * 0.5
      rings << ring(bevel, inner_radius + bevel, @thickness)
      rings << ring(0, inner_radius, @thickness * 0.6)
    end

    def ring(offset, radius, z)
      inset = radius - offset
      right = @width - inset
      top = @height - inset
      corners = [[right, top], [inset, top], [inset, inset], [right, inset]]
      corners.each_with_index.flat_map do |(cx, cy), corner|
        ARC.map do |cos, sin|
          dx, dy = [[cos, sin], [-sin, cos], [-cos, -sin], [sin, -cos]][corner]
          [cx + (dx * radius), cy + (dy * radius), z]
        end
      end
    end
  end
end
