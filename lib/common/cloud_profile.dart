/// Cloud-managed profiles share the high namespace bit, legacy and shared
/// subscriptions alike.
bool isCloudManagedProfileId(int id) => (id & (1 << 62)) != 0;
