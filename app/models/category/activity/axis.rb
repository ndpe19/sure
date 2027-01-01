# A value axis with round steps that holds every amount and zero.
class Category::Activity::Axis
  STEPS = 4
  ROUND_STEPS = [ 1, 2, 2.5, 5, 10 ].freeze

  def initialize(amounts)
    @highest = [ *amounts, 0 ].max.to_d
    @lowest = [ *amounts, 0 ].min.to_d
  end

  def ticks
    @ticks ||= ((@lowest / step).floor..[ (@highest / step).ceil, 1 ].max).map { |count| count * step }
  end

  # How far up the axis the amount is, in percent.
  def position(amount)
    ((amount - ticks.first) / (ticks.last - ticks.first) * 100).to_f.round(2)
  end

  private
    def step
      @step ||= begin
        rough = [ (@highest - @lowest) / STEPS, 1.to_d ].max
        magnitude = 10.to_d**Math.log10(rough).floor
        ROUND_STEPS.map { |round| round.to_d * magnitude }.find { |candidate| candidate >= rough }
      end
    end
end
