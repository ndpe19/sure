class ProgressBarComponentPreview < ViewComponent::Preview
  # @param percent number
  # @param tone select ["success", "warning", "destructive", "neutral"]
  # @param size select ["md", "hairline"]
  # @param label text
  def default(percent: 65, tone: "neutral", size: "md", label: nil)
    render DS::ProgressBar.new(percent: percent, tone: tone.to_sym, size: size.to_sym, label: label.presence)
  end

  # @!group Sizes
  def regular
    render DS::ProgressBar.new(percent: 65, tone: :success)
  end

  def hairline
    render DS::ProgressBar.new(percent: 65, tone: :success, size: :hairline)
  end
  # @!endgroup
end
