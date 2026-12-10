# frozen_string_literal: true

module Scimable
  module Protocol
    # Implicit attributes are not emitted in schema-specific discovery documents.
    module CommonAttributes
      module_function

      def descriptors(external_id: false)
        attrs = [attribute("id", required: true, mutability: "readOnly", returned: "always", uniqueness: "global", caseExact: true),
          attribute("schemas", multiValued: true, required: true, caseExact: true),
          attribute("meta", type: "complex", mutability: "readOnly", subAttributes: [
            attribute("resourceType", mutability: "readOnly", caseExact: true),
            attribute("created", type: "dateTime", mutability: "readOnly"),
            attribute("lastModified", type: "dateTime", mutability: "readOnly"),
            attribute("location", type: "reference", mutability: "readOnly", referenceTypes: ["uri"]),
            attribute("version", mutability: "readOnly", caseExact: true)])]
        attrs << attribute("externalId", caseExact: true) if external_id
        attrs
      end

      def attribute(name, type: "string", **options)
        { name: name, type: type, multiValued: false, required: false, mutability: "readWrite",
          returned: "default", uniqueness: "none" }.merge(type == "string" ? { caseExact: false } : {}).merge(options)
      end
    end
  end
end
