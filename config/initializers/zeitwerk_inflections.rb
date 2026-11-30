# Preserve this existing public acronym without changing URL/URI inflection
# globally (other services intentionally use ordinary Url/Uri constant names).
Rails.autoloaders.each do |loader|
  loader.inflector.inflect("numbered_page_url" => "NumberedPageURL")
end
