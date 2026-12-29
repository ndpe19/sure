# Counts a refund against the spending of its category instead of as income.
#
# Every top-level category is either an income or a spending category, decided
# once from its whole history: money in is an income category's total, and a
# refund that lowers a spending category's. Because the side never depends on
# the period, days add up to months and months to the report, and a month that
# holds only a refund shows less spending, not more income.
#
# Uncategorized money has no category to be refunded to, so it keeps the
# direction it moved in.
class IncomeStatement::RefundNetting
  # `history` is the IncomeStatement::Totals rows of the family's whole history.
  def initialize(history)
    nets = history.each_with_object(Hash.new(0)) do |row, sums|
      root_id = row.parent_category_id || row.category_id
      next unless root_id && DIRECTIONS.key?(row.classification)

      sums[root_id] += DIRECTIONS.fetch(row.classification) * row.total.to_d
    end
    @income_root_ids = nets.filter_map { |root_id, net| root_id if net.positive? }.to_set
  end

  # The side ("income" or "expense") that money moving in the given direction
  # counts on. `root_category_id` is nil for uncategorized money.
  def side(root_category_id, direction)
    return direction if root_category_id.nil?

    @income_root_ids.include?(root_category_id) ? "income" : "expense"
  end

  # An amount signed for its side: negative when it lowers the side's total.
  def signed(root_category_id, direction, amount)
    side(root_category_id, direction) == direction ? amount : -amount
  end

  # Net { income:, expense: } of a set of totals rows.
  def sums(rows)
    rows.each_with_object({ income: 0.to_d, expense: 0.to_d }) do |row, result|
      next unless DIRECTIONS.key?(row.classification)

      root_id = row.parent_category_id || row.category_id
      result[side(root_id, row.classification).to_sym] += signed(root_id, row.classification, row.total.to_d)
    end
  end

  DIRECTIONS = { "income" => 1, "expense" => -1 }.freeze
  private_constant :DIRECTIONS
end
