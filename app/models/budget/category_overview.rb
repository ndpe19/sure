# The category list of the budget page. A line always stays under its parent,
# over budget or not. Fixed groups come first, from the largest budget to the
# smallest; the flexible ones follow, from the most used to the least.
class Budget::CategoryOverview
  # One budget category with the figures the list prints for it.
  class Line
    attr_reader :budget_category

    delegate :category, :actual_spending, :any_over_budget?, :inherits_parent_budget?, :own_amount?, to: :budget_category

    def initialize(budget_category)
      @budget_category = budget_category
    end

    # Spends from its parent's budget, so it has no budget or remainder of its own.
    def shared?
      inherits_parent_budget? && budget_category.budgeted?
    end

    def budgeted
      budget_category.budgeted_spending.to_d
    end

    # Money kept from the months before. A parent leaves out what its
    # subcategories kept, which their own lines show.
    def rolled_over
      budget_category.rolled_over_amount.to_d
    end

    def remaining
      return nil if shared?
      return -actual_spending if inherits_parent_budget?

      budget_category.available_to_spend
    end

    def percent_spent
      shared? ? 0 : budget_category.bar_width_percent
    end

    def used?
      [ budgeted, rolled_over, actual_spending ].any?(&:positive?)
    end
  end

  # A parent line with its subcategories. Those with no budget and no spending
  # are kept apart in `unused_lines`.
  class Group
    attr_reader :line, :lines, :unused_lines

    delegate :budget_category, :category, to: :line

    def initialize(line, lines)
      @line = line
      @lines, @unused_lines = lines.partition(&:used?)
      @lines.sort_by! { |child| [ -child.budgeted, -child.actual_spending, child.category.display_name ] }
    end

    def fixed?
      category.fixed_expense?
    end

    def used?
      line.used? || lines.any?
    end

    def over_budget?
      line.any_over_budget? || over_budget_count.positive?
    end

    # Subcategories over their own budget; the parent's line speaks for itself.
    def over_budget_count
      lines.count(&:any_over_budget?)
    end
  end

  Section = Data.define(:key, :groups) do
    def budgeted
      groups.sum { |group| group.line.budgeted }
    end

    def actual_spending
      groups.sum { |group| group.line.actual_spending }
    end

    def remaining
      groups.sum { |group| group.line.remaining }
    end

    def over_budget?
      groups.any?(&:over_budget?)
    end
  end

  def initialize(budget)
    @budget = budget
  end

  # Every parent category in page order, used or not.
  def groups
    @groups ||= fixed_groups + flexible_groups
  end

  # The groups with a budget or spending. "Uncategorized" is no parent of
  # anything, but its spending counts, so it closes the flexible section.
  def sections
    @sections ||= [
      Section.new(key: :fixed, groups: fixed_groups.select(&:used?)),
      Section.new(key: :flexible, groups: [ *flexible_groups, uncategorized_group ].select(&:used?))
    ].reject { |section| section.groups.empty? }
  end

  def over_budget?
    @budget.initialized? && sections.any?(&:over_budget?)
  end

  def uncategorized_group
    @uncategorized_group ||= Group.new(Line.new(@budget.uncategorized_budget_category), [])
  end

  private
    def fixed_groups
      @fixed_groups ||= all_groups.select(&:fixed?).sort_by { |group| [ -group.line.budgeted, group.category.display_name ] }
    end

    def flexible_groups
      @flexible_groups ||= all_groups.reject(&:fixed?).sort_by { |group| [ -times_used(group), group.category.display_name ] }
    end

    def all_groups
      @all_groups ||= BudgetCategory::Group.for(@budget.budget_categories).map do |group|
        Group.new(Line.new(group.budget_category), group.budget_subcategories.map { |child| Line.new(child) })
      end
    end

    def times_used(group)
      [ group.line, *group.lines, *group.unused_lines ].sum do |line|
        @budget.recent_transaction_counts.fetch(line.category.id, 0)
      end
    end
end
