const username = process.env.MONGO_APP_USERNAME;
const password = process.env.MONGO_APP_PASSWORD;

if (!username || !password) {
  throw new Error(
    "MongoDB application credentials are missing"
  );
}

const appDb = db.getSiblingDB("clothingstore");

if (!appDb.getUser(username)) {
  appDb.createUser({
    user: username,
    pwd: password,
    roles: [
      {
        role: "readWrite",
        db: "clothingstore"
      }
    ]
  });

  print("Clothing Store database user created.");
} else {
  print("Clothing Store database user already exists.");
}