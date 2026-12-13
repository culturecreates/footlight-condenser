# Controlled complex/missing cases; never restored real data.
require 'stringio'
require 'zlib'
require 'base64'
raise 'Disposable UI database required' unless Rails.env.test? && ActiveRecord::Base.connection_db_config.database=='footlight_condenser_event_review_ui_test'
buffer=StringIO.new;previous=$stdout
begin
  $stdout=buffer
  load Rails.root.join('script/event_review/seed_browser_fixture.rb')
ensure
  $stdout=previous
end
base=JSON.parse(buffer.string);site=Website.find(base.fetch('website_id'));event=RdfsClass.find_by!(name:'Event')
pages=[site.webpages.find(base.fetch('default_page_id')),Statement.find(base.fetch('targets')[4]).webpage]
{
 'Event type'=>['Dance · Music','xsd:anyURI'], 'Event status'=>['EventScheduled','xsd:anyURI'],
 'Attendance mode'=>['OfflineEventAttendanceMode','xsd:anyURI'], 'Performed by'=>[['Company A','Person',['Company A · Montréal','https://example.org/A']].to_json,'xsd:anyURI'],
 'AggregateOffer URL'=>['https://tickets.example/performance/123','xsd:anyURI'], 'AggregateOffer note'=>['Includes taxes; fees vary by performance.','xsd:string']
}.each do |label,(value,datatype)|
  property=Property.find_or_create_by!(rdfs_class:event,label:label){|p|p.uri="http://schema.org/#{label.delete(' ')}";p.value_datatype=datatype}
  source=site.sources.create!(property:property,selected:true,language:'',algorithm_value:'manual=controlled presentation fixture')
  pages.each_with_index{|page,index|page.statements.create!(source:source,cache:index==1&&label=='Event status' ? '[[]]' : value,selected_individual:true,status:'updated')}
end
fr=pages.first;en=site.webpages.find(base.fetch('english_page_id'))
title='Concert du solstice — une rencontre exceptionnelle entre les langages du mouvement et de la musique'
[fr,en].each do |page|
 page.statements.joins(source: :property).where(properties:{label:'Title'}).each{|row|row.update_columns(cache:title)}
 page.statements.joins(source: :property).where(properties:{label:'Description'}).each{|row|row.update_columns(cache:(page.language=='fr' ? 'La danse rencontre la musique dans un récit sensible et foisonnant. ' : 'Dance meets music in an expressive and richly layered performance. ')*100)}
end
row=fr.statements.joins(source: :property).find_by!(properties:{label:'Dates'})
row.update_columns(cache:((1..24).map{|day|"2027-05-#{day.to_s.rjust(2,'0')}T20:00:00-04:00"}+['2027-05-25T00:07:03-04:00','2027-05-25T00:07:03-04:00']).to_json)
width=112;height=72
pixels=(0...height).map{|y|"\0"+(0...width).map{|x|[25+x,50+y,180-(x%60)].pack('C*')}.join}.join
chunk=->(kind,data){[data.bytesize].pack('N')+kind+data+[Zlib.crc32(kind+data)].pack('N')}
png="\x89PNG\r\n\x1a\n".b+chunk.call('IHDR',[width,height,8,2,0,0,0].pack('NNCCCCC'))+chunk.call('IDAT',Zlib::Deflate.deflate(pixels))+chunk.call('IEND','')
url="https://images.example/#{site.seedurl}/poster.png";key=Distillator::WringerUrlKey.call(url)
asset=Distillator::FetchCache.create!(uri_key:key.uri_key,normalized_url:url,body:"data:image/png;base64,#{Base64.strict_encode64(png)}",http_response_code:200,successful_refresh:1.hour.ago,scrape_date:1.hour.ago)
fr.statements.joins(source: :property).find_by!(properties:{label:'Photo'}).update_columns(cache:url)
# A retained valid Price must not conceal its failed latest extraction.
pages.last.statements.joins(source: :property).find_by!(properties:{label:'Price'}).update_columns(fetch_provenance:{'attempt'=>{'result'=>'failed'}})
report={source:ENV.fetch('REVIEW_SOURCE'),source_tree:ENV.fetch('REVIEW_TREE'),working_tree_clean:true,fixture:'controlled_complex_and_missing_primary_content',screenshot_directory:ENV.fetch('REVIEW_SCREENSHOTS'),
 above_fold_cases:pages.each_with_index.map{|page,index|{name:index.zero? ? 'complex-bilingual-thumbnail' : 'missing-dates-failed-retained-price',website_id:site.id,webpage_id:page.id}},
 before:EventReviewFixtureFingerprints.call(site),asset_id:asset.id,asset_fingerprint:Digest::SHA256.hexdigest(JSON.generate(asset.attributes.as_json))}
report[:simultaneous_cases] = report[:above_fold_cases] if ENV['REVIEW_SIMULTANEOUS'] == '1'
puts JSON.generate(report)
