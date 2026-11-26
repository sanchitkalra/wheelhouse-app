interface User { id: number; name: string }

export function greet(u: User): string {
  // template string and number
  return `hello ${u.name} #${u.id ?? 0}`;
}

const users: User[] = [{ id: 1, name: "Ada" }];
console.log(users.map(greet));
