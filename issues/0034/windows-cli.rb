class WindowsCli < Formula
  desc "List macOS windows and tell when a permission prompt is waiting"
  homepage "https://github.com/brennanMKE/Windows"
  url "https://github.com/brennanMKE/Windows/archive/refs/tags/1.1.1.tar.gz"
  sha256 "21f21d3e027a6a1644ba1ba2b7a3935727a0a121bf0b102292d155f4c4fc0678"
  license "MIT"

  depends_on macos: :tahoe
  uses_from_macos "swift" => :build

  def install
    %w[windows promptwatch].each do |tool|
      system "swift", "build", "--disable-sandbox", "--configuration", "release", "--product", tool
      bin.install ".build/release/#{tool}"
    end
    doc.install "docs/promptwatch-events.md"
  end

  test do
    # Neither command looks at the screen here.
    assert_match "--bundle-id", shell_output("#{bin}/windows --help")
    assert_match version.to_s, shell_output("#{bin}/promptwatch --version")
  end
end
