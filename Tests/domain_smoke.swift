import Foundation
@main struct Smoke {
 static func main() {
  assert(ApplicationState.submitted.frenchLabel == "Envoyée")
  assert(ApplicationState.rejected.frenchLabel == "Non retenue")
  assert(KutanaFormat.xaf(15000).contains("15"))
  let record = ListingRecord(id: UUID(), seller_id: UUID(), category: "Téléphones", title: "Téléphone", description: "Occasion", city: "Brazzaville", price_xaf: 15000, status: "published", created_at: Date())
  let data = try! JSONEncoder().encode(record)
  let copy = try! JSONDecoder().decode(ListingRecord.self, from: data)
  assert(copy.price_xaf == 15000)
  func relay(_ url: String) -> JobRelay {
   JobRelay(reference: "JOB260004970", source_url: url, title: "Assistante administrative",
     company: "Dream Services", city: "Brazzaville", contract_type: "CDI", closes_on: "2026-12-23")
  }
  let acpe = relay("https://www.acpe.cg/details-offre-emplois/4970")
  assert(acpe.officialURL != nil)
  assert(acpe.readableDeadline == "23/12/2026")
  assert(relay("https://www.acpe.cg.evil.example/details-offre-emplois/4970").officialURL == nil)
  assert(relay("https://www.acpe.cg/details-offre-emplois/4970?redirect=other").officialURL == nil)
  assert(relay("http://www.acpe.cg/details-offre-emplois/4970").officialURL == nil)
  print("Domain smoke tests: OK")
 }
}
