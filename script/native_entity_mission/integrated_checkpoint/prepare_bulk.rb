require_relative 'qa_preload'
ActiveRecord::Base.logger=Logger.new(File::NULL)
Rails.logger.level=Logger::FATAL
site=Website.find(114)
base='https://publisher.example/mission-g6/'
venue=EntityLinking::PlaceWriter.create(website:site,request_key:'11223344-5566-4788-8999-aabbccddeeff',fields:{'Name'=>'Mission bulk independent venue'},metadata_source:base+'venue',independent_verified:true,allow_incomplete:true)
amb=[]
2.times do |n|
 amb << EntityLinking::PlaceWriter.create(website:site,request_key:"11223344-5566-4788-8999-aabbccddee#{n}0",fields:{'Name'=>"Mission ambiguous venue #{n}",'alternateName'=>'Mission ambiguous alias'},metadata_source:base+"ambiguous-#{n}",independent_verified:true,allow_incomplete:true)
end
klass=RdfsClass.find_by!(name:'Event')
properties=%w[Title Dates Location].to_h { |name| [name,Property.find_by!(rdfs_class:klass,label:name)] }
rows={}
%i[first second broken deferred ambiguous reviewed].each do |kind|
 next if site.webpages.exists?(url:base+kind.to_s)
 name=kind==:ambiguous ? 'Mission ambiguous alias' : 'Mission bulk independent venue'
 page=site.webpages.create!(url:base+kind.to_s,rdf_uri:"footlight:mission-g6-#{kind}",rdfs_class:klass,language:'fr')
 properties.each do |label,property|
  code=case label
  when 'Title' then "manual=Mission #{kind}"
  when 'Dates' then 'manual=2027-12-20T19:00:00-05:00'
  else kind==:broken ? 'ruby=raise "isolated fixture failure"' : "manual=#{name}"
  end
  src=site.sources.create!(property:property,selected:true,language:label=='Title' ? 'fr' : '',algorithm_value:code)
  cache=case label
  when 'Title' then "Mission #{kind}"
  when 'Dates' then '["2027-12-20T19:00:00-05:00"]'
  else [name,'Place'].to_json
  end
  row=page.statements.create!(source:src,cache:cache,status:'ok',manual:label!='Location'||kind==:reviewed,selected_individual:true)
  row.update_columns(status:'missing') if label=='Location'
 end
end
%i[first second broken deferred ambiguous reviewed].each do |kind|
 page=site.webpages.find_by!(url:base+kind.to_s)
 row=page.statements.joins(source: :property).find_by!(properties:{label:'Location'})
 rows[kind]={statement_id:row.id,page_id:page.id,cache:row.cache,manual:row.manual?,rdf_uri:page.rdf_uri,before_row_md5:ActiveRecord::Base.connection.select_value("SELECT md5(row_to_json(t)::text) FROM (SELECT * FROM statements WHERE id=#{row.id}) t")}
end
puts JSON.pretty_generate(website_id:114,rows:rows,venue_uri:venue.resource_uri,ambiguous_uris:amb.map(&:resource_uri),scope:'Controlled synthetic Events and local Places on reduced recovered-data clone; deferred row uses isolated transport fixture.')
