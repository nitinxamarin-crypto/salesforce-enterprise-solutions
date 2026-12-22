/**
 * Replaceable external carrier status provider contract.
 * Swap MockCarrierStatusProvider with an HttpCarrierStatusProvider using a Named Credential
 * without changing any Agentforce action inputs, outputs, or Lightning Type renderers.
 */
public interface ICarrierStatusProvider {
    String getProviderName();
    Boolean isSimulated();
    Map<String, CarrierStatusRecord> lookupBatch(List<String> lookupReferences);
}
