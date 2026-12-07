# Result of creating a charge: the id at the provider and where the customer is sent to pay.
module Gateway
  Charge = Data.define(:external_id, :pay_url)
end
