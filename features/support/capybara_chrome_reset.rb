# Chrome 158+ rejects the wildcard origin Capybara 3.40.0 uses during reset.
# Remove when upgrading to a release containing teamcapybara/capybara@0a1a87bbcee0.
require 'capybara'

module CapybaraChromeReset
  def reset!
    return unless @browser
    return super if chromedriver_version < 73

    switch_to_window(window_handles.first)
    window_handles.drop(1).each { |window| close_window(window) }

    timer = Capybara::Helpers.timer(expire_in: 10)
    begin
      origin = Addressable::URI.parse(current_url)&.origin
      clear_storage unless uniform_storage_clear?
      @browser.navigate.to('about:blank')
      wait_for_empty_page(timer)
    rescue *unhandled_alert_errors
      accept_unhandled_reset_alert
      retry
    end

    clear_browser_data(origin)
  end

  private

  def clear_browser_data(origin)
    execute_cdp('Storage.clearDataForOrigin', origin: '*', storageTypes: storage_types_to_clear)
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    execute_cdp('Network.clearBrowserCookies')
    return unless clear_all_storage? && origin&.start_with?('http://', 'https://')

    execute_cdp('Storage.clearDataForOrigin', origin: origin, storageTypes: 'local_storage')
  end
end

if Capybara::VERSION == '3.40.0'
  Capybara::Selenium::Driver::ChromeDriver.prepend(CapybaraChromeReset)
end
