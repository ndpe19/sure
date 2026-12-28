# A straight "X% of one thing" bar; DS::ProgressRing is its round counterpart.
#
# `size: :md` is the regular bar. `size: :hairline` is a faint thin line that
# can stand in for the divider under a row, for lists where each row carries its
# own progress and a full bar per row would be too loud.
#
# The bar is decorative unless it gets a `label:`; leave it out when the figures
# are printed next to the bar.
class DS::ProgressBar < DesignSystemComponent
  SIZES = {
    md: "h-1.5",
    hairline: "h-0.5"
  }.freeze

  TONES = {
    md: { success: "bg-success", warning: "bg-warning", destructive: "bg-destructive", neutral: "bg-inverse" },
    hairline: { success: "bg-success/50", warning: "bg-warning/50", destructive: "bg-destructive/60", neutral: "bg-subdued" }
  }.freeze

  attr_reader :label, :opts

  # @param percent [Numeric] filled share, clamped to 0..100
  # @param tone [Symbol] :success, :warning, :destructive or :neutral
  # @param size [Symbol] :md or :hairline
  # @param label [String, nil] accessible name; makes the bar a progressbar for assistive tech
  # @param opts [Hash] forwarded to the track; :class merges with the base classes
  def initialize(percent:, tone: :neutral, size: :md, label: nil, **opts)
    @percent = percent
    @tone = tone.to_sym
    @size = SIZES.key?(size.to_sym) ? size.to_sym : :md
    @label = label
    @opts = opts
  end

  def clamped_percent
    @percent.to_f.clamp(0.0, 100.0).round(1)
  end

  def track_classes
    class_names("rounded-full overflow-hidden bg-surface-inset", SIZES[@size], opts[:class])
  end

  def fill_classes
    class_names("h-full rounded-full", TONES[@size].fetch(@tone, TONES[@size][:neutral]))
  end

  def track_opts
    return { aria: { hidden: true } }.deep_merge(opts.except(:class)) if label.blank?

    { role: "progressbar", aria: { valuenow: clamped_percent.round, valuemin: 0, valuemax: 100, label: label } }.deep_merge(opts.except(:class))
  end

  erb_template <<~ERB
    <%= tag.div class: track_classes, **track_opts do %>
      <%= tag.div class: fill_classes, style: "inline-size: \#{clamped_percent}%" %>
    <% end %>
  ERB
end
