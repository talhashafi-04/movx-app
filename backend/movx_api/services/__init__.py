"""Business rules for each kind of write, apart from HTTP (A16). Routers parse the request, call one function
here and shape the answer. Each function does its whole change in one transaction: it commits once at the end,
or raises before anything is committed."""
